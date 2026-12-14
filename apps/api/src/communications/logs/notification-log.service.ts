import { HttpStatus, Injectable } from "@nestjs/common";
import { AppErrorCode } from "../../common/app-error-codes";
import { AppException } from "../../common/app-exception";
import { paginate } from "../../common/pagination";
import { PolicyService } from "../../authorization/policy.service";
import { Prisma } from "../../prisma/generated-prisma";
import { PrismaService } from "../../prisma/prisma.service";
import {
  TenantContextService,
  TenantContextValue,
} from "../../tenant/tenant-context.service";
import { NotificationLogQueryDto } from "../dto/notification-log.dto";

@Injectable()
export class NotificationLogService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly tenantContext: TenantContextService,
    private readonly policy: PolicyService,
  ) {}

  async list(actorUserId: string, query: NotificationLogQueryDto) {
    const context = this.requireTenant();
    if (query.propertyId) {
      if (
        !(await this.policy.can(actorUserId, "notifications.view", {
          propertyId: query.propertyId,
          tenantContext: context,
        }))
      ) {
        throw this.notFound();
      }
    } else if (context.roleKey !== "owner_admin") {
      throw this.notFound();
    }

    const where: Prisma.NotificationLogWhereInput = {
      organizationId: context.organizationId,
      ...(query.status ? { status: query.status } : {}),
      ...(query.channel ? { channel: query.channel } : {}),
      ...(query.type ? { type: query.type } : {}),
      ...(query.propertyId ? { propertyId: query.propertyId } : {}),
      ...(query.tenantId ? { tenantId: query.tenantId } : {}),
      ...(query.invoiceId ? { invoiceId: query.invoiceId } : {}),
      ...(context.roleKey !== "owner_admin" && !query.propertyId
        ? { propertyId: { in: context.propertyIds } }
        : {}),
    };
    return paginate(
      query.page,
      query.limit,
      (skip, take) =>
        this.prisma.notificationLog.findMany({
          where,
          include: {
            property: { select: { id: true, name: true } },
            tenant: {
              select: { id: true, firstName: true, lastName: true },
            },
            invoice: { select: { id: true, number: true } },
          },
          orderBy: [{ createdAt: "desc" }, { id: "desc" }],
          skip,
          take,
        }),
      () => this.prisma.notificationLog.count({ where }),
    );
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
