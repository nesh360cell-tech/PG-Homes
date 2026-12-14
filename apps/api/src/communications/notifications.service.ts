import { HttpStatus, Injectable, Logger } from "@nestjs/common";
import { InjectQueue } from "@nestjs/bullmq";
import { Queue } from "bullmq";
import { AppErrorCode } from "../common/app-error-codes";
import { AppException } from "../common/app-exception";
import {
  NotificationChannel,
  NotificationStatus,
  NotificationType,
  Prisma,
} from "../prisma/generated-prisma";
import { PrismaService } from "../prisma/prisma.service";
import {
  TenantContextService,
  TenantContextValue,
} from "../tenant/tenant-context.service";
import { COMMUNICATIONS_QUEUE } from "./communications.constants";

export interface EnqueueNotificationInput {
  organizationId: string;
  propertyId?: string | null;
  tenantId?: string | null;
  invoiceId?: string | null;
  allocationId?: string | null;
  channel: NotificationChannel;
  type: NotificationType;
  idempotencyKey: string;
  payload: {
    recipient: string;
    templateName?: string;
    params?: Prisma.JsonObject;
  };
}

@Injectable()
export class NotificationsService {
  private readonly logger = new Logger(NotificationsService.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly tenantContext: TenantContextService,
    @InjectQueue(COMMUNICATIONS_QUEUE)
    private readonly queue: Queue,
  ) {}

  async enqueue(input: EnqueueNotificationInput) {
    try {
      let row;
      try {
        row = await this.prisma.notificationLog.create({
          data: {
            organizationId: input.organizationId,
            propertyId: input.propertyId ?? null,
            tenantId: input.tenantId ?? null,
            invoiceId: input.invoiceId ?? null,
            allocationId: input.allocationId ?? null,
            channel: input.channel,
            type: input.type,
            status: NotificationStatus.QUEUED,
            recipient: input.payload.recipient,
            templateName: input.payload.templateName,
            params: input.payload.params,
            idempotencyKey: input.idempotencyKey,
          },
        });
      } catch (error) {
        if (
          error instanceof Prisma.PrismaClientKnownRequestError &&
          error.code === "P2002"
        ) {
          const existing = await this.prisma.notificationLog.findFirst({
            where: {
              organizationId: input.organizationId,
              idempotencyKey: input.idempotencyKey,
            },
          });
          return existing;
        }
        throw error;
      }
      await this.queueExisting(row);
      return row;
    } catch (error) {
      this.logger.error(
        "Could not enqueue notification",
        error instanceof Error ? error.stack : undefined,
      );
      return null;
    }
  }

  async retry(notificationLogId: string, actorUserId: string) {
    const context = this.requireTenant();
    const current = await this.prisma.notificationLog.findFirst({
      where: {
        id: notificationLogId,
        organizationId: context.organizationId,
      },
    });
    if (
      !current ||
      (current.status !== NotificationStatus.FAILED &&
        current.status !== NotificationStatus.SKIPPED)
    ) {
      throw this.notFound();
    }
    const updated = await this.prisma.notificationLog.update({
      where: { id: current.id },
      data: {
        status: NotificationStatus.QUEUED,
        attempts: 0,
        failureCode: null,
        failureReason: null,
        skipReason: null,
        providerMessageId: null,
        queuedAt: new Date(),
        lastAttemptAt: null,
        sentAt: null,
        deliveredAt: null,
        readAt: null,
        retriedByUserId: actorUserId,
      },
    });
    await this.prisma.auditEvent.create({
      data: {
        organizationId: context.organizationId,
        propertyId: current.propertyId ?? undefined,
        actorUserId,
        action: "notification.retried",
        entityType: "NotificationLog",
        entityId: current.id,
        metadata: {
          status: current.status,
          idempotencyKey: current.idempotencyKey,
        },
      },
    });
    await this.queueExisting(updated);
    return updated;
  }

  private async queueExisting(row: {
    id: string;
    organizationId: string;
  }): Promise<void> {
    try {
      await this.queue.add(
        "send",
        {
          notificationLogId: row.id,
          organizationId: row.organizationId,
        },
        {
          jobId: `notification-${row.id}`,
          attempts: 5,
          backoff: { type: "exponential", delay: 30_000 },
          removeOnComplete: 200,
          removeOnFail: 200,
        },
      );
    } catch (error) {
      this.logger.error(
        "Could not add notification job",
        error instanceof Error ? error.stack : undefined,
      );
    }
  }

  private requireTenant(): TenantContextValue {
    const context = this.tenantContext.current();
    if (!context) throw this.notFound();
    return context;
  }

  private notFound(): AppException {
    return new AppException(
      HttpStatus.NOT_FOUND,
      AppErrorCode.NOT_FOUND,
      "Resource not found",
    );
  }
}
