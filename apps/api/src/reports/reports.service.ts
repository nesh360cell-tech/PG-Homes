import { HttpStatus, Injectable } from '@nestjs/common';
import {
  AllocationStatus,
  InvoiceStatus,
  LedgerDirection,
  LedgerEntryType,
  PropertyType,
  ReportRunType,
} from '../prisma/generated-prisma';
import { PermissionKey } from '../authorization/permission-catalog';
import { PolicyService } from '../authorization/policy.service';
import { AppErrorCode } from '../common/app-error-codes';
import { AppException } from '../common/app-exception';
import { PrismaService } from '../prisma/prisma.service';
import {
  TenantContextService,
  TenantContextValue,
} from '../tenant/tenant-context.service';
import {
  CreateReportRunDto,
  ReportQueryDto,
  ReportRunListQueryDto,
} from './dto/reports.dto';

type ReportProperty = {
  id: string;
  name: string;
  type: PropertyType | null;
};
type DateRange = { from?: Date; toExclusive?: Date };
type ReportFilters = Pick<ReportQueryDto, 'propertyId' | 'propertyType'>;

const REPORT_ROLES = ['owner_admin', 'manager', 'finance'] as const;

function dateRange(query: Pick<ReportQueryDto, 'from' | 'to'>): DateRange {
  const from = query.from ? new Date(query.from) : undefined;
  let toExclusive = query.to ? new Date(query.to) : undefined;
  if (query.to && /^\d{4}-\d{2}-\d{2}$/.test(query.to)) {
    toExclusive = new Date(query.to);
    toExclusive.setUTCDate(toExclusive.getUTCDate() + 1);
  } else if (toExclusive) {
    toExclusive = new Date(toExclusive.getTime() + 1);
  }
  return { from, toExclusive };
}

function isWithinRange(date: Date | null, range: DateRange): boolean {
  if (!range.from && !range.toExclusive) return true;
  return (
    date !== null &&
    (!range.from || date >= range.from) &&
    (!range.toExclusive || date < range.toExclusive)
  );
}

function monthKey(date: Date): string {
  return `${date.getUTCFullYear()}-${String(date.getUTCMonth() + 1).padStart(2, '0')}`;
}

function sixMonthEnds(now: Date): Date[] {
  const firstMonth = new Date(
    Date.UTC(now.getUTCFullYear(), now.getUTCMonth() - 5, 1),
  );
  return Array.from({ length: 6 }, (_, index) => {
    const year = firstMonth.getUTCFullYear();
    const month = firstMonth.getUTCMonth() + index;
    const monthEnd = new Date(Date.UTC(year, month + 1, 0, 23, 59, 59, 999));
    return monthEnd > now ? now : monthEnd;
  });
}

function selectedPeriodEnd(query: ReportQueryDto, now: Date): Date {
  const range = dateRange(query);
  if (!range.toExclusive) return now;
  const end = new Date(range.toExclusive.getTime() - 1);
  return end > now ? now : end;
}

function previousPeriod(query: ReportQueryDto, now: Date): DateRange {
  const current = dateRange(query);
  if (current.from && current.toExclusive) {
    const duration = current.toExclusive.getTime() - current.from.getTime();
    return {
      from: new Date(current.from.getTime() - duration),
      toExclusive: current.from,
    };
  }
  const end = new Date(selectedPeriodEnd(query, now).getTime() - 30 * 24 * 60 * 60 * 1000);
  return {
    from: new Date(end.getTime() - 30 * 24 * 60 * 60 * 1000),
    toExclusive: end,
  };
}

function reportPermissions(type: ReportRunType): PermissionKey[] {
  switch (type) {
    case ReportRunType.OCCUPANCY:
      return ['allocation.read'];
    case ReportRunType.FINANCIAL:
      return ['invoice.summary.read'];
    case ReportRunType.TENANTS:
      return ['allocation.read', 'tenant.read'];
    case ReportRunType.PROPERTY_PERFORMANCE:
    case ReportRunType.CUSTOM:
      return ['allocation.read', 'invoice.summary.read'];
  }
}

@Injectable()
export class ReportsService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly tenantContext: TenantContextService,
    private readonly policy: PolicyService,
  ) {}

  async occupancy(actorUserId: string, query: ReportQueryDto) {
    const properties = await this.accessibleProperties(
      actorUserId,
      query,
      ['allocation.read'],
      ['owner_admin', 'manager'],
    );
    const organizationId = this.requireTenant().organizationId;
    const now = new Date();
    const periodEnd = selectedPeriodEnd(query, now);
    const priorRange = previousPeriod(query, now);
    const priorAt = priorRange.toExclusive
      ? new Date(priorRange.toExclusive.getTime() - 1)
      : new Date(periodEnd.getTime() - 30 * 24 * 60 * 60 * 1000);
    const trendEnds = sixMonthEnds(now);

    const data = await Promise.all(
      properties.map(async (property) => {
        const hierarchy = this.activePropertyHierarchy(property.id);
        const [totalBeds, allocations] = await Promise.all([
          this.prisma.bed.count({
            where: {
              organizationId,
              isActive: true,
              ...hierarchy,
            },
          }),
          this.prisma.allocation.findMany({
            where: {
              organizationId,
              status: { not: AllocationStatus.CANCELLED },
              startedAt: { lte: now },
              tenant: { is: { isActive: true } },
              bed: { is: { isActive: true, ...hierarchy } },
            },
            select: {
              bedId: true,
              tenantId: true,
              startedAt: true,
              endedAt: true,
            },
          }),
        ]);
        const snapshot = (at: Date) => {
          const beds = new Set<string>();
          const tenants = new Set<string>();
          for (const allocation of allocations) {
            if (
              allocation.startedAt <= at &&
              (allocation.endedAt === null || allocation.endedAt > at)
            ) {
              beds.add(allocation.bedId);
              tenants.add(allocation.tenantId);
            }
          }
          return {
            occupiedBeds: beds.size,
            activeTenants: tenants.size,
            occupancyPercent:
              totalBeds === 0
                ? 0
                : Math.round((beds.size / totalBeds) * 10000) / 100,
          };
        };
        const current = snapshot(periodEnd);
        const previous = snapshot(priorAt);
        return {
          propertyId: property.id,
          propertyName: property.name,
          propertyType: property.type,
          totalBeds,
          activeTenants: current.activeTenants,
          occupiedBeds: current.occupiedBeds,
          vacantBeds: Math.max(totalBeds - current.occupiedBeds, 0),
          occupancyPercent: current.occupancyPercent,
          previousActiveTenants: previous.activeTenants,
          previousOccupancyPercent: previous.occupancyPercent,
          monthlyOccupancy: trendEnds.map((end) => ({
            month: monthKey(end),
            totalBeds,
            ...snapshot(end),
          })),
        };
      }),
    );
    return { data };
  }

  async collections(actorUserId: string, query: ReportQueryDto) {
    const properties = await this.accessibleProperties(
      actorUserId,
      query,
      ['invoice.summary.read'],
      ['owner_admin', 'manager', 'finance'],
    );
    const organizationId = this.requireTenant().organizationId;
    const now = new Date();
    const selectedRange = dateRange(query);
    const previousRange = previousPeriod(query, now);
    const selectedAsOf = selectedPeriodEnd(query, now);
    const previousAsOf = previousRange.toExclusive
      ? new Date(previousRange.toExclusive.getTime() - 1)
      : new Date(selectedAsOf.getTime() - 30 * 24 * 60 * 60 * 1000);
    const trendMonths = sixMonthEnds(now);

    const data = await Promise.all(
      properties.map(async (property) => {
        const monthly = new Map(
          trendMonths.map((month) => [
            monthKey(month),
            { invoicedPaise: 0n, paidPaise: 0n },
          ]),
        );
        const allocations = await this.prisma.allocation.findMany({
          where: {
            organizationId,
            bed: {
              is: {
                room: {
                  is: {
                    floor: {
                      is: {
                        building: { is: { propertyId: property.id } },
                      },
                    },
                  },
                },
              },
            },
          },
          select: { id: true },
        });
        const allocationIds = allocations.map(({ id }) => id);
        const invoices =
          allocationIds.length === 0
            ? []
            : await this.prisma.invoice.findMany({
                where: {
                  organizationId,
                  allocationId: { in: allocationIds },
                  status: { not: InvoiceStatus.DRAFT },
                },
                select: {
                  totalPaise: true,
                  status: true,
                  dueAt: true,
                  issuedAt: true,
                  ledgerEntries: {
                    select: {
                      type: true,
                      direction: true,
                      amountPaise: true,
                      createdAt: true,
                    },
                  },
                },
              });

        let invoicedPaise = 0n;
        let paidPaise = 0n;
        let pendingPaise = 0n;
        let overduePaise = 0n;
        let previousInvoicedPaise = 0n;
        let previousPaidPaise = 0n;
        let previousPendingPaise = 0n;
        let previousOverduePaise = 0n;
        let paidInvoiceCount = 0;
        let pendingInvoiceCount = 0;
        let overdueInvoiceCount = 0;

        for (const invoice of invoices) {
          let selectedLedgerNet = 0n;
          let previousLedgerNet = 0n;
          for (const entry of invoice.ledgerEntries) {
            const signedAmount =
              entry.direction === LedgerDirection.IN
                ? entry.amountPaise
                : -entry.amountPaise;
            if (entry.createdAt <= selectedAsOf) {
              selectedLedgerNet += signedAmount;
            }
            if (entry.createdAt <= previousAsOf) {
              previousLedgerNet += signedAmount;
            }
            const isCollection =
              (entry.type === LedgerEntryType.PAYMENT &&
                entry.direction === LedgerDirection.IN) ||
              (entry.type === LedgerEntryType.REFUND &&
                entry.direction === LedgerDirection.OUT);
            if (!isCollection) continue;

            if (isWithinRange(entry.createdAt, selectedRange)) {
              paidPaise += signedAmount;
            }
            if (isWithinRange(entry.createdAt, previousRange)) {
              previousPaidPaise += signedAmount;
            }
            const month = monthly.get(monthKey(entry.createdAt));
            if (month) month.paidPaise += signedAmount;
          }

          if (
            invoice.status === InvoiceStatus.CANCELLED ||
            !invoice.issuedAt
          ) {
            continue;
          }
          const month = monthly.get(monthKey(invoice.issuedAt));
          if (month) month.invoicedPaise += invoice.totalPaise;

          const selected = isWithinRange(invoice.issuedAt, selectedRange);
          const previous = isWithinRange(invoice.issuedAt, previousRange);
          if (!selected && !previous) continue;
          if (selected) invoicedPaise += invoice.totalPaise;
          if (previous) previousInvoicedPaise += invoice.totalPaise;
          const selectedBalance = invoice.totalPaise - selectedLedgerNet;
          const selectedOutstanding =
            selectedBalance > 0n ? selectedBalance : 0n;
          const previousBalance = invoice.totalPaise - previousLedgerNet;
          const previousOutstanding =
            previousBalance > 0n ? previousBalance : 0n;
          if (selectedOutstanding === 0n) {
            if (selected) {
              paidInvoiceCount += 1;
            }
          }
          const selectedOverdue =
            invoice.dueAt !== null && invoice.dueAt < selectedAsOf;
          const priorOverdue =
            invoice.dueAt !== null && invoice.dueAt < previousAsOf;
          if (selected && selectedOutstanding > 0n) {
            if (selectedOverdue) {
              overduePaise += selectedOutstanding;
              overdueInvoiceCount += 1;
            } else {
              pendingPaise += selectedOutstanding;
              pendingInvoiceCount += 1;
            }
          }
          if (previous && previousOutstanding > 0n) {
            if (priorOverdue) previousOverduePaise += previousOutstanding;
            else previousPendingPaise += previousOutstanding;
          }
        }
        return {
          propertyId: property.id,
          propertyName: property.name,
          propertyType: property.type,
          invoicedPaise: invoicedPaise.toString(),
          paidPaise: paidPaise.toString(),
          pendingPaise: pendingPaise.toString(),
          overduePaise: overduePaise.toString(),
          previousInvoicedPaise: previousInvoicedPaise.toString(),
          previousPaidPaise: previousPaidPaise.toString(),
          previousPendingPaise: previousPendingPaise.toString(),
          previousOverduePaise: previousOverduePaise.toString(),
          monthlyCollections: trendMonths.map((month) => {
            const values = monthly.get(monthKey(month))!;
            return {
              month: monthKey(month),
              invoicedPaise: values.invoicedPaise.toString(),
              paidPaise: values.paidPaise.toString(),
            };
          }),
          paidInvoiceCount,
          pendingInvoiceCount,
          overdueInvoiceCount,
        };
      }),
    );
    return { data };
  }

  async listRuns(actorUserId: string, query: ReportRunListQueryDto) {
    const properties = await this.accessibleProperties(
      actorUserId,
      query,
      ['invoice.summary.read'],
      REPORT_ROLES,
    );
    const context = this.requireTenant();
    const allowedPropertyIds = properties.map(({ id }) => id);
    const where = {
      organizationId: context.organizationId,
      OR: [
        { propertyId: { in: allowedPropertyIds } },
        { propertyId: null },
      ],
    };
    const [total, runs] = await Promise.all([
      this.prisma.reportRun.count({ where }),
      this.prisma.reportRun.findMany({
        where,
        orderBy: { generatedAt: 'desc' },
        skip: (query.page - 1) * query.limit,
        take: query.limit,
        include: {
          property: { select: { id: true, name: true } },
          generatedBy: { select: { id: true, name: true } },
        },
      }),
    ]);
    return {
      data: runs,
      page: query.page,
      limit: query.limit,
      total,
    };
  }

  async createRun(actorUserId: string, input: CreateReportRunDto) {
    const permissions = [
      ...reportPermissions(input.type),
      'export.create' as const,
    ];
    const properties = await this.accessibleProperties(
      actorUserId,
      input,
      permissions,
      REPORT_ROLES,
    );
    if (input.propertyId && properties.length === 0) throw this.notFound();
    const context = this.requireTenant();
    const periodStart = new Date(input.from);
    const periodEnd = new Date(input.to);
    const run = await this.prisma.reportRun.create({
      data: {
        organizationId: context.organizationId,
        name: input.name.trim(),
        type: input.type,
        propertyId: input.propertyId ?? null,
        periodStart,
        periodEnd,
        parameters: {
          from: input.from,
          to: input.to,
          ...(input.propertyType ? { propertyType: input.propertyType } : {}),
        },
        generatedById: actorUserId,
      },
      include: {
        property: { select: { id: true, name: true } },
        generatedBy: { select: { id: true, name: true } },
      },
    });
    return run;
  }

  async getRun(actorUserId: string, runId: string) {
    const run = await this.findRun(actorUserId, runId);
    await this.ensureRunAccess(actorUserId, run, false);
    return {
      ...run,
      report: await this.runReport(actorUserId, run),
    };
  }

  async downloadRun(actorUserId: string, runId: string) {
    const run = await this.findRun(actorUserId, runId);
    await this.ensureRunAccess(actorUserId, run, true);
    const report = await this.runReport(actorUserId, run);
    return {
      fileName: `${run.name.trim().replace(/[^a-zA-Z0-9_-]+/g, '-') || 'report'}.csv`,
      csv: this.toCsv(run.type, report),
    };
  }

  private async runReport(actorUserId: string, run: {
    type: ReportRunType;
    propertyId: string | null;
    parameters: unknown;
  }) {
    const parameters =
      typeof run.parameters === 'object' && run.parameters !== null
        ? (run.parameters as Record<string, unknown>)
        : {};
    const query: ReportQueryDto = {
      propertyId: run.propertyId ?? undefined,
      from: typeof parameters.from === 'string' ? parameters.from : undefined,
      to: typeof parameters.to === 'string' ? parameters.to : undefined,
      propertyType:
        typeof parameters.propertyType === 'string'
          ? (parameters.propertyType as PropertyType)
          : undefined,
    };
    const needsOccupancy =
      run.type === ReportRunType.OCCUPANCY ||
      run.type === ReportRunType.TENANTS ||
      run.type === ReportRunType.PROPERTY_PERFORMANCE ||
      run.type === ReportRunType.CUSTOM;
    const needsCollections =
      run.type === ReportRunType.FINANCIAL ||
      run.type === ReportRunType.PROPERTY_PERFORMANCE ||
      run.type === ReportRunType.CUSTOM;
    const [occupancy, collections] = await Promise.all([
      needsOccupancy ? this.occupancy(actorUserId, query) : { data: [] },
      needsCollections ? this.collections(actorUserId, query) : { data: [] },
    ]);
    return { occupancy: occupancy.data, collections: collections.data };
  }

  private toCsv(
    type: ReportRunType,
    report: {
      occupancy: Array<Record<string, unknown>>;
      collections: Array<Record<string, unknown>>;
    },
  ): string {
    const cell = (value: unknown) => {
      const text = value === null || value === undefined ? '' : String(value);
      const safe = /^[=+\-@]/.test(text) ? `'${text}` : text;
      return `"${safe.replace(/"/g, '""')}"`;
    };
    const rupees = (value: unknown) => {
      const paise = BigInt(value?.toString() ?? '0');
      const absolute = paise < 0n ? -paise : paise;
      return `${paise < 0n ? '-' : ''}${absolute / 100n}.${(absolute % 100n)
        .toString()
        .padStart(2, '0')}`;
    };
    const rows: unknown[][] = [];
    if (type === ReportRunType.OCCUPANCY) {
      rows.push(['Property', 'Month', 'Total beds', 'Occupied beds', 'Active tenants', 'Occupancy %']);
      for (const property of report.occupancy) {
        const monthly = Array.isArray(property.monthlyOccupancy)
          ? (property.monthlyOccupancy as Array<Record<string, unknown>>)
          : [];
        for (const month of monthly) {
          rows.push([
            property.propertyName,
            month.month,
            month.totalBeds,
            month.occupiedBeds,
            month.activeTenants,
            month.occupancyPercent,
          ]);
        }
      }
    } else if (type === ReportRunType.TENANTS) {
      rows.push(['Property', 'Active tenants']);
      for (const property of report.occupancy) {
        rows.push([property.propertyName, property.activeTenants]);
      }
    } else if (type === ReportRunType.FINANCIAL) {
      rows.push(['Property', 'Invoiced (INR)', 'Collected (INR)', 'Pending (INR)', 'Overdue (INR)']);
      for (const property of report.collections) {
        rows.push([
          property.propertyName,
          rupees(property.invoicedPaise),
          rupees(property.paidPaise),
          rupees(property.pendingPaise),
          rupees(property.overduePaise),
        ]);
      }
    } else {
      rows.push([
        'Property',
        'Occupancy %',
        'Active tenants',
        'Invoiced (INR)',
        'Collected (INR)',
        'Pending (INR)',
        'Overdue (INR)',
      ]);
      const collections = new Map(
        report.collections.map((property) => [property.propertyId, property]),
      );
      for (const property of report.occupancy) {
        const financial = collections.get(property.propertyId);
        rows.push([
          property.propertyName,
          property.occupancyPercent,
          property.activeTenants,
          rupees(financial?.invoicedPaise),
          rupees(financial?.paidPaise),
          rupees(financial?.pendingPaise),
          rupees(financial?.overduePaise),
        ]);
      }
    }
    return rows.map((row) => row.map(cell).join(',')).join('\r\n');
  }

  private async findRun(actorUserId: string, runId: string) {
    const context = this.requireTenant();
    const run = await this.prisma.reportRun.findFirst({
      where: { id: runId, organizationId: context.organizationId },
      include: {
        property: { select: { id: true, name: true } },
        generatedBy: { select: { id: true, name: true } },
      },
    });
    if (!run) throw this.notFound();
    await this.ensureRunAccess(actorUserId, run, false);
    return run;
  }

  private async ensureRunAccess(
    actorUserId: string,
    run: {
      type: ReportRunType;
      propertyId: string | null;
      parameters: unknown;
    },
    requireExport: boolean,
  ) {
    const parameters =
      typeof run.parameters === 'object' && run.parameters !== null
        ? (run.parameters as Record<string, unknown>)
        : {};
    const query: ReportFilters = {
      propertyId: run.propertyId ?? undefined,
      propertyType:
        typeof parameters.propertyType === 'string'
          ? (parameters.propertyType as PropertyType)
          : undefined,
    };
    const permissions = reportPermissions(run.type);
    if (requireExport) permissions.push('export.create');
    const properties = await this.accessibleProperties(
      actorUserId,
      query,
      permissions,
      REPORT_ROLES,
    );
    if (run.propertyId && properties.length === 0) throw this.notFound();
  }

  private async accessibleProperties(
    actorUserId: string,
    query: ReportFilters,
    permissions: readonly PermissionKey[],
    allowedRoles: readonly string[],
  ): Promise<ReportProperty[]> {
    const context = this.requireTenant();
    if (!allowedRoles.includes(context.roleKey)) throw this.forbidden();
    const properties = await this.prisma.property.findMany({
      where: {
        organizationId: context.organizationId,
        isActive: true,
        ...(query.propertyId ? { id: query.propertyId } : {}),
        ...(query.propertyType ? { type: query.propertyType } : {}),
        ...(!query.propertyId && context.roleKey !== 'owner_admin'
          ? { id: { in: context.propertyIds } }
          : {}),
      },
      select: { id: true, name: true, type: true },
      orderBy: { name: 'asc' },
    });
    if (query.propertyId && properties.length === 0) throw this.notFound();
    if (properties.length === 0) {
      for (const permission of permissions) {
        if (
          !(await this.policy.can(actorUserId, permission, {
            tenantContext: context,
          }))
        ) {
          throw this.forbidden();
        }
      }
    }
    const allowed = await Promise.all(
      properties.map(async (property) => {
        const options = { propertyId: property.id, tenantContext: context };
        for (const permission of permissions) {
          if (!(await this.policy.can(actorUserId, permission, options))) {
            return false;
          }
        }
        return true;
      }),
    );
    if (query.propertyId && !allowed[0]) throw this.notFound();
    if (properties.length > 0 && !allowed.some(Boolean)) throw this.forbidden();
    return properties.filter((_, index) => allowed[index]);
  }

  private activePropertyHierarchy(propertyId: string) {
    return {
      room: {
        is: {
          isActive: true,
          floor: {
            is: {
              isActive: true,
              building: { is: { isActive: true, propertyId } },
            },
          },
        },
      },
    };
  }

  private requireTenant(): TenantContextValue {
    const context = this.tenantContext.current();
    if (!context) throw this.forbidden();
    return context;
  }

  private forbidden(): AppException {
    return new AppException(
      HttpStatus.FORBIDDEN,
      AppErrorCode.FORBIDDEN,
      'Permission denied',
    );
  }

  private notFound(): AppException {
    return new AppException(
      HttpStatus.NOT_FOUND,
      AppErrorCode.NOT_FOUND,
      'Resource not found',
    );
  }
}
