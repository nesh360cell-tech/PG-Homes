import { createHash, createHmac, timingSafeEqual } from "node:crypto";
import { Injectable, Logger } from "@nestjs/common";
import { InjectQueue } from "@nestjs/bullmq";
import { Queue } from "bullmq";
import {
  NotificationChannel,
  NotificationStatus,
} from "../../prisma/generated-prisma";
import { PrismaService } from "../../prisma/prisma.service";
import { normalizeToE164 } from "../domain/phone";
import { COMMUNICATIONS_QUEUE } from "../communications.constants";

interface MetaWebhookPayload {
  entry?: unknown;
}

@Injectable()
export class WhatsAppWebhookService {
  private readonly logger = new Logger(WhatsAppWebhookService.name);

  constructor(
    private readonly prisma: PrismaService,
    @InjectQueue(COMMUNICATIONS_QUEUE) private readonly queue: Queue,
  ) {}

  verifyHandshake(mode: string | undefined, token: string | undefined): boolean {
    const expected = process.env.WHATSAPP_WEBHOOK_VERIFY_TOKEN;
    if (!expected || !token || mode !== "subscribe") return false;
    const expectedHash = createHash("sha256").update(expected).digest();
    const suppliedHash = createHash("sha256").update(token).digest();
    return timingSafeEqual(expectedHash, suppliedHash);
  }

  verifySignature(rawBody: Buffer | undefined, signature: string | undefined) {
    const secret = process.env.WHATSAPP_APP_SECRET;
    if (
      !secret ||
      !rawBody ||
      !signature ||
      !/^sha256=[a-f\d]{64}$/i.test(signature)
    ) {
      return false;
    }
    const expected = createHmac("sha256", secret).update(rawBody).digest();
    const supplied = Buffer.from(signature.slice("sha256=".length), "hex");
    return supplied.length === expected.length && timingSafeEqual(expected, supplied);
  }

  async enqueueVerifiedPayload(payload: MetaWebhookPayload): Promise<void> {
    const stablePayload = JSON.stringify(payload);
    const digest = createHash("sha256")
      .update(stablePayload)
      .digest("hex")
      .slice(0, 40);
    try {
      await this.queue.add(
        "whatsapp-webhook-event",
        { payload },
        {
          jobId: `whatsapp-webhook-${digest}`,
          attempts: 5,
          backoff: { type: "exponential", delay: 1_000 },
          removeOnComplete: 200,
          removeOnFail: 200,
        },
      );
    } catch {
      this.logger.error("Could not enqueue a verified WhatsApp webhook event");
    }
  }

  async processPayload(payload: MetaWebhookPayload): Promise<void> {
    const entries = Array.isArray(payload?.entry) ? payload.entry : [];
    for (const rawEntry of entries) {
      const entry = this.record(rawEntry);
      const changes = Array.isArray(entry?.changes) ? entry.changes : [];
      for (const rawChange of changes) {
        const change = this.record(rawChange);
        const value = this.record(change?.value);
        const metadata = this.record(value?.metadata);
        const phoneNumberId = this.text(metadata?.phone_number_id);
        if (!phoneNumberId) continue;
        const organization = await this.findOrganizationForNumber(
          phoneNumberId,
          this.text(entry?.id),
        );
        if (!organization) continue;

        const statuses = Array.isArray(value?.statuses) ? value.statuses : [];
        for (const rawStatus of statuses) {
          await this.processStatus(organization.id, rawStatus);
        }
        const messages = Array.isArray(value?.messages) ? value.messages : [];
        for (const rawMessage of messages) {
          await this.processInboundMessage(
            organization.id,
            phoneNumberId,
            rawMessage,
          );
        }
      }
    }
  }

  private async findOrganizationForNumber(
    phoneNumberId: string,
    wabaId: string | null,
  ): Promise<{ id: string } | null> {
    const integrations = await this.prisma.organizationIntegration.findMany({
      where: {
        channel: NotificationChannel.WHATSAPP,
        config: {
          path: ["phoneNumberId"],
          equals: phoneNumberId,
        },
      },
      select: { organizationId: true, config: true },
      take: 3,
    });
    const matches = integrations.filter((integration) => {
      const config = this.record(integration.config);
      return (
        this.text(config?.phoneNumberId) === phoneNumberId &&
        (!wabaId || this.text(config?.wabaId) === wabaId)
      );
    });
    if (matches.length !== 1) return null;
    return { id: matches[0].organizationId };
  }

  private async processStatus(
    organizationId: string,
    rawStatus: unknown,
  ): Promise<void> {
    const status = this.record(rawStatus);
    const providerMessageId = this.text(status?.id);
    const remoteStatus = this.text(status?.status)?.toLowerCase();
    if (!providerMessageId || !remoteStatus) return;
    const notification = await this.prisma.notificationLog.findFirst({
      where: {
        organizationId,
        channel: NotificationChannel.WHATSAPP,
        providerMessageId,
      },
      select: { id: true, status: true },
    });
    if (!notification) return;

    if (remoteStatus === "sent") {
      if (
        notification.status === NotificationStatus.QUEUED ||
        notification.status === NotificationStatus.SENDING
      ) {
        await this.prisma.notificationLog.updateMany({
          where: {
            id: notification.id,
            status: {
              in: [NotificationStatus.QUEUED, NotificationStatus.SENDING],
            },
          },
          data: { status: NotificationStatus.SENT, sentAt: this.eventTime(status) },
        });
      }
      return;
    }
    if (remoteStatus === "delivered") {
      if (
        notification.status === NotificationStatus.QUEUED ||
        notification.status === NotificationStatus.SENDING ||
        notification.status === NotificationStatus.SENT
      ) {
        await this.prisma.notificationLog.updateMany({
          where: {
            id: notification.id,
            status: {
              in: [
                NotificationStatus.QUEUED,
                NotificationStatus.SENDING,
                NotificationStatus.SENT,
              ],
            },
          },
          data: {
            status: NotificationStatus.DELIVERED,
            sentAt: notification.status === NotificationStatus.SENT
              ? undefined
              : this.eventTime(status),
            deliveredAt: this.eventTime(status),
          },
        });
      }
      return;
    }
    if (remoteStatus === "read") {
      if (
        notification.status === NotificationStatus.QUEUED ||
        notification.status === NotificationStatus.SENDING ||
        notification.status === NotificationStatus.SENT ||
        notification.status === NotificationStatus.DELIVERED
      ) {
        await this.prisma.notificationLog.updateMany({
          where: {
            id: notification.id,
            status: {
              in: [
                NotificationStatus.QUEUED,
                NotificationStatus.SENDING,
                NotificationStatus.SENT,
                NotificationStatus.DELIVERED,
              ],
            },
          },
          data: {
            status: NotificationStatus.READ,
            sentAt:
              notification.status === NotificationStatus.QUEUED ||
              notification.status === NotificationStatus.SENDING
                ? this.eventTime(status)
                : undefined,
            deliveredAt:
              notification.status === NotificationStatus.DELIVERED
                ? undefined
                : this.eventTime(status),
            readAt: this.eventTime(status),
          },
        });
      }
      return;
    }
    if (
      remoteStatus === "failed" &&
      notification.status !== NotificationStatus.DELIVERED &&
      notification.status !== NotificationStatus.READ &&
      notification.status !== NotificationStatus.FAILED
    ) {
      const errors = Array.isArray(status?.errors) ? status.errors : [];
      const firstError = this.record(errors[0]);
      const failureCode = this.text(firstError?.code);
      const failureReason = this.text(firstError?.title);
      await this.prisma.notificationLog.updateMany({
        where: {
          id: notification.id,
          status: {
            in: [
              NotificationStatus.QUEUED,
              NotificationStatus.SENDING,
              NotificationStatus.SENT,
            ],
          },
        },
        data: {
          status: NotificationStatus.FAILED,
          failureCode: failureCode?.slice(0, 64) ?? "WHATSAPP_DELIVERY_FAILED",
          failureReason: this.safeText(failureReason),
          lastAttemptAt: this.eventTime(status),
        },
      });
    }
  }

  private async processInboundMessage(
    organizationId: string,
    phoneNumberId: string,
    rawMessage: unknown,
  ): Promise<void> {
    const message = this.record(rawMessage);
    if (this.text(message?.type)?.toLowerCase() !== "text") return;
    const text = this.record(message?.text);
    const body = this.text(text?.body)?.trim().toUpperCase();
    if (body !== "STOP" && body !== "UNSUBSCRIBE") return;
    const normalized = normalizeToE164(this.text(message?.from));
    if (!normalized) return;
    const digits = normalized.slice(1);
    const localDigits = digits.startsWith("91") ? digits.slice(2) : digits;
    const tenants = await this.prisma.tenant.findMany({
      where: {
        organizationId,
        phone: {
          endsWith: localDigits.length >= 8 ? localDigits.slice(-10) : digits,
        },
      },
      select: {
        id: true,
        propertyId: true,
        phone: true,
        whatsappOptedOutAt: true,
      },
    });
    const matchingTenants = tenants.filter(
      (tenant) => normalizeToE164(tenant.phone) === normalized,
    );
    for (const tenant of matchingTenants) {
      if (tenant.whatsappOptedOutAt) continue;
      await this.prisma.$transaction(async (transaction) => {
        const updated = await transaction.tenant.updateMany({
          where: {
            id: tenant.id,
            organizationId,
            whatsappOptedOutAt: null,
          },
          data: { whatsappOptedOutAt: this.eventTime(message) },
        });
        if (updated.count !== 1) return;
        await transaction.auditEvent.create({
          data: {
            organizationId,
            propertyId: tenant.propertyId ?? undefined,
            actorUserId: null,
            action: "tenant.whatsapp.opted_out",
            entityType: "Tenant",
            entityId: tenant.id,
            metadata: {
              source: "whatsapp_webhook",
              phoneNumberId,
            },
          },
        });
      });
    }
  }

  private eventTime(value: Record<string, unknown> | null): Date {
    const seconds = Number(value?.timestamp);
    return Number.isFinite(seconds) && seconds > 0
      ? new Date(seconds * 1000)
      : new Date();
  }

  private safeText(value: string | null): string | null {
    if (!value) return null;
    return [...value]
      .map((character) => {
        const code = character.charCodeAt(0);
        return code <= 0x1f || code === 0x7f ? " " : character;
      })
      .join("")
      .slice(0, 500);
  }

  private record(value: unknown): Record<string, unknown> | null {
    return typeof value === "object" && value !== null && !Array.isArray(value)
      ? (value as Record<string, unknown>)
      : null;
  }

  private text(value: unknown): string | null {
    return typeof value === "string" && value.trim() ? value.trim() : null;
  }
}
