import { HttpStatus, Injectable } from '@nestjs/common';
import { Prisma } from "../prisma/generated-prisma";
import { AppErrorCode } from '../common/app-error-codes';
import { AppException } from '../common/app-exception';
import { Page, paginate } from '../common/pagination';
import { PolicyService } from '../authorization/policy.service';
import { PrismaService } from '../prisma/prisma.service';
import { TenantContextService } from '../tenant/tenant-context.service';
import { AuditEventsQueryDto } from './dto/audit-events-query.dto';

const SENSITIVE_FIELD =
  /password|token|secret|authorization|cookie|api.?key|credential|card.?number|cvv|bank.?account|account.?number|routing.?number|email|phone|mobile|date.?of.?birth|address/i;

export function maskSensitiveAuditFields(value: unknown): unknown {
  if (Array.isArray(value)) {
    return value.map(maskSensitiveAuditFields);
  }
  if (typeof value !== 'object' || value === null) return value;

  return Object.fromEntries(
    Object.entries(value).map(([key, nestedValue]) => [
      key,
      SENSITIVE_FIELD.test(key)
        ? '[REDACTED]'
        : maskSensitiveAuditFields(nestedValue),
    ]),
  );
}

@Injectable()
export class AuditEventsService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly tenantContext: TenantContextService,
    private readonly policy: PolicyService,
  ) {}

  async list(
    actorUserId: string,
    query: AuditEventsQueryDto,
  ): Promise<Page<Record<string, unknown>>> {
    const context = await this.requireAuditContext(actorUserId);
    const where = this.buildWhere(context, query, true);
    const result = await paginate(
      query.page,
      query.limit,
      (skip, take) =>
        query.status === 'FAILED'
          ? Promise.resolve([])
          : this.prisma.auditEvent.findMany({
              where,
              select: {
                id: true,
                organizationId: true,
                propertyId: true,
                property: { select: { id: true, name: true } },
                actorUserId: true,
                actor: { select: { name: true } },
                action: true,
                entityType: true,
                entityId: true,
                reason: true,
                metadata: true,
                createdAt: true,
              },
              orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
              skip,
              take,
            }),
      () =>
        query.status === 'FAILED'
          ? Promise.resolve(0)
          : this.prisma.auditEvent.count({ where }),
    );

    return {
      ...result,
      data: result.data.map((event) => ({
        ...event,
        status: 'SUCCESS',
        metadata: maskSensitiveAuditFields(event.metadata),
      })),
    };
  }

  async summary(actorUserId: string, query: AuditEventsQueryDto) {
    const context = await this.requireAuditContext(actorUserId);
    const where = this.buildWhere(context, query, true);
    const scopeWhere = this.buildWhere(context, new AuditEventsQueryDto(), false);
    const [total, users, actions, modules, properties] = await Promise.all([
      this.prisma.auditEvent.count({ where }),
      this.prisma.auditEvent.findMany({
        where: { ...where, actorUserId: { not: null } },
        distinct: ['actorUserId'],
        select: {
          actorUserId: true,
          actor: { select: { name: true } },
        },
        orderBy: { actorUserId: 'asc' },
      }),
      this.prisma.auditEvent.findMany({
        where: scopeWhere,
        distinct: ['action'],
        select: { action: true },
        orderBy: { action: 'asc' },
      }),
      this.prisma.auditEvent.findMany({
        where: scopeWhere,
        distinct: ['entityType'],
        select: { entityType: true },
        orderBy: { entityType: 'asc' },
      }),
      this.prisma.property.findMany({
        where: {
          organizationId: context.organizationId,
          ...(context.roleKey === 'owner_admin'
            ? {}
            : { id: { in: context.propertyIds } }),
        },
        select: { id: true, name: true },
        orderBy: { name: 'asc' },
      }),
    ]);

    return {
      totalActivities: total,
      uniqueUsers: users.length,
      successful: total,
      failed: 0,
      filters: {
        users: users.map((user) => ({
          id: user.actorUserId!,
          name: user.actor?.name ?? user.actorUserId!,
        })),
        actions: actions.map(({ action }) => action),
        modules: modules.map(({ entityType }) => entityType),
        properties,
      },
    };
  }

  private async requireAuditContext(actorUserId: string) {
    const context = this.tenantContext.current();
    if (!context || context.userId !== actorUserId) {
      throw new AppException(
        HttpStatus.FORBIDDEN,
        AppErrorCode.FORBIDDEN,
        'An organization session is required',
      );
    }
    if (
      !(await this.policy.can(actorUserId, 'audit.read', {
        tenantContext: context,
      }))
    ) {
      throw new AppException(
        HttpStatus.FORBIDDEN,
        AppErrorCode.FORBIDDEN,
        'Permission denied',
      );
    }
    return context;
  }

  private buildWhere(
    context: NonNullable<ReturnType<TenantContextService['current']>>,
    query: AuditEventsQueryDto,
    includeFilters: boolean,
  ): Prisma.AuditEventWhereInput {
    const accessiblePropertyIds =
      context.roleKey === 'owner_admin'
        ? undefined
        : query.propertyId
          ? context.propertyIds.filter(
              (propertyId) => propertyId === query.propertyId,
            )
          : context.propertyIds;
    const from = includeFilters && query.from ? new Date(query.from) : undefined;
    const to = includeFilters && query.to ? new Date(query.to) : undefined;
    if (includeFilters && query.to && /^\d{4}-\d{2}-\d{2}$/.test(query.to) && to) {
      to.setUTCHours(23, 59, 59, 999);
    }

    if (from && to && from > to) {
      throw new AppException(
        HttpStatus.BAD_REQUEST,
        AppErrorCode.VALIDATION_FAILED,
        'The from date must be earlier than or equal to the to date',
      );
    }

    const search = includeFilters ? query.search?.trim() : undefined;
    return {
      organizationId: context.organizationId,
      ...(accessiblePropertyIds
        ? { propertyId: { in: accessiblePropertyIds } }
        : {}),
      ...(includeFilters && context.roleKey === 'owner_admin' && query.propertyId
        ? { propertyId: query.propertyId }
        : {}),
      ...(includeFilters && query.actorUserId
        ? { actorUserId: query.actorUserId }
        : {}),
      ...(includeFilters && query.action ? { action: query.action } : {}),
      ...(includeFilters && query.entityType
        ? { entityType: query.entityType }
        : {}),
      ...(from || to
        ? {
            createdAt: {
              ...(from ? { gte: from } : {}),
              ...(to ? { lte: to } : {}),
            },
          }
        : {}),
      ...(search
        ? {
            OR: [
              { action: { contains: search, mode: 'insensitive' } },
              { entityType: { contains: search, mode: 'insensitive' } },
              { entityId: { contains: search, mode: 'insensitive' } },
              { reason: { contains: search, mode: 'insensitive' } },
              {
                actor: {
                  is: { name: { contains: search, mode: 'insensitive' } },
                },
              },
            ],
          }
        : {}),
    };
  }
}
