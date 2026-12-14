import { ForbiddenException, Injectable } from '@nestjs/common';
import { withAuditRequestIp } from '../common/audit-request-ip';
import { PrismaClient } from "../prisma/generated-prisma";
import { PrismaService } from '../prisma/prisma.service';
import { TenantContextService } from './tenant-context.service';

const ORGANIZATION_MODELS = new Set([
  'Property',
  'Building',
  'Floor',
  'Room',
  'Bed',
  'UserMembership',
  'RolePermission',
  'PropertyAssignment',
  'Tenant',
  'Lead',
  'Booking',
  'Allocation',
  'Invoice',
  'InvoiceLine',
  'Payment',
  'Refund',
  'PaymentOrder',
  'PaymentAttempt',
  'ProviderEvent',
  'LedgerEntry',
  'Receipt',
  'DepositSettlement',
  'SettlementDeduction',
  'Complaint',
  'Visitor',
  'Notice',
  'Expense',
  'Subscription',
  'AuditEvent',
  'SupportTicket',
  'SupportTicketMessage',
  'IntakeRequest',
  'ChangeRequest',
  'Link',
  'LinkCategory',
]);

type ScopedData = Record<string, unknown> | Array<Record<string, unknown>>;
function createScopedClient(
  prisma: PrismaClient,
  tenantContext: TenantContextService,
) {
  return prisma.$extends({
    query: {
      $allModels: {
        $allOperations({ model, operation, args, query }) {
          const context = tenantContext.current();
          if (!context) {
            throw new ForbiddenException('Tenant context is required');
          }
          if (
            model !== 'Organization' &&
            model !== 'Role' &&
            !ORGANIZATION_MODELS.has(model)
          ) {
            return query(args);
          }
          const scopedArgs = scopeTenantQueryArgs(
            model,
            operation,
            args as ScopedArgs,
            context.organizationId,
          );
          return query(scopedArgs as typeof args);
        },
      },
    },
  });
}

type TenantModelDelegates = Pick<
  ReturnType<typeof createScopedClient>,
  | 'organization'
  | 'property'
  | 'building'
  | 'floor'
  | 'room'
  | 'bed'
  | 'user'
  | 'userMembership'
  | 'role'
  | 'permission'
  | 'rolePermission'
  | 'propertyAssignment'
  | 'tenant'
  | 'lead'
  | 'booking'
  | 'allocation'
  | 'invoice'
  | 'invoiceLine'
  | 'payment'
  | 'refund'
  | 'paymentOrder'
  | 'paymentAttempt'
  | 'providerEvent'
  | 'ledgerEntry'
  | 'receipt'
  | 'depositSettlement'
  | 'settlementDeduction'
  | 'complaint'
  | 'visitor'
  | 'notice'
  | 'expense'
  | 'plan'
  | 'subscription'
  | 'auditEvent'
  | 'supportTicket'
  | 'supportTicketMessage'
  | 'intakeRequest'
  | 'changeRequest'
  | 'link'
  | 'linkCategory'
>;
type ScopedArgs = Record<string, unknown> & {
  where?: Record<string, unknown>;
  data?: ScopedData;
  create?: Record<string, unknown>;
  update?: Record<string, unknown>;
};

function scopeWhere(
  model: string,
  where: Record<string, unknown> | undefined,
  organizationId: string,
  operation: string,
): Record<string, unknown> {
  const isRead =
    operation.startsWith('find') ||
    operation === 'count' ||
    operation === 'aggregate' ||
    operation === 'groupBy';
  const tenantCondition =
    model === 'Organization'
      ? { id: organizationId }
      : (model === 'Role' || model === 'RolePermission') && isRead
        ? {
            OR: [
              { organizationId: null },
              { organizationId },
            ],
          }
        : { organizationId };

  return { AND: [tenantCondition, ...(where ? [where] : [])] };
}

function scopeData(data: ScopedData | undefined, organizationId: string): ScopedData | undefined {
  if (!data) return data;
  const scopedRecord = (record: Record<string, unknown>) => ({
    ...record,
    organizationId,
  });
  return Array.isArray(data) ? data.map(scopedRecord) : scopedRecord(data);
}

export function scopeTenantQueryArgs(
  model: string,
  operation: string,
  args: ScopedArgs,
  organizationId: string,
): ScopedArgs {
  if (
    model !== 'Organization' &&
    model !== 'Role' &&
    !ORGANIZATION_MODELS.has(model)
  ) {
    return args;
  }

  const scoped: ScopedArgs = { ...args };
  const isCreate =
    operation === 'create' ||
    operation === 'createMany' ||
    operation === 'createManyAndReturn';
  if (!isCreate) {
    scoped.where = scopeWhere(model, args.where, organizationId, operation);
  }

  if (model === 'Organization') {
    const forceId = (data: Record<string, unknown> | undefined) =>
      data ? { ...data, id: organizationId } : data;
    if (operation === 'create') {
      scoped.data = forceId(args.data as Record<string, unknown> | undefined);
    } else if (
      operation === 'createMany' ||
      operation === 'createManyAndReturn'
    ) {
      throw new ForbiddenException(
        'Bulk organization creation is unavailable in tenant scope',
      );
    } else if (operation === 'upsert') {
      scoped.create = forceId(args.create);
      scoped.update = forceId(args.update);
    } else if (
      operation === 'update' ||
      operation === 'updateMany' ||
      operation === 'updateManyAndReturn'
    ) {
      scoped.data = forceId(args.data as Record<string, unknown> | undefined);
    }
  } else {
    if (isCreate) {
      scoped.data = scopeData(args.data, organizationId);
    } else if (operation === 'upsert') {
      scoped.create = { ...args.create, organizationId };
      scoped.update = { ...args.update, organizationId };
    } else if (
      operation === 'update' ||
      operation === 'updateMany' ||
      operation === 'updateManyAndReturn'
    ) {
      scoped.data = scopeData(
        args.data as Record<string, unknown> | undefined,
        organizationId,
      );
    }
  }

  return scoped;
}

@Injectable()
export class TenantPrismaService {
  readonly client: TenantModelDelegates;

  constructor(
    prisma: PrismaService,
    tenantContext: TenantContextService,
  ) {
    const scopedClient = createScopedClient(prisma, tenantContext);
    const unscopedOperations = new Set([
      '$queryRaw',
      '$queryRawUnsafe',
      '$executeRaw',
      '$executeRawUnsafe',
      '$extends',
      '$transaction',
    ]);
    this.client = withAuditRequestIp(new Proxy(scopedClient, {
      get(target, property) {
        if (
          typeof property === 'string' &&
          unscopedOperations.has(property)
        ) {
          return () => {
            throw new ForbiddenException(
              'Raw queries and client extensions are unavailable in tenant scope',
            );
          };
        }
        return Reflect.get(target, property, target);
      },
    }));
  }
}
