import { createHash } from "node:crypto";
import { HttpStatus, Injectable, Logger, Optional } from "@nestjs/common";
import { InjectQueue } from "@nestjs/bullmq";
import { Queue } from "bullmq";
import { EmailVerificationService } from "../auth/email-verification.service";
import {
  IntakeRequestStatus,
  LeadStatus,
  Prisma,
} from "../prisma/generated-prisma";
import { AppErrorCode } from "../common/app-error-codes";
import { AppException } from "../common/app-exception";
import { paginate } from "../common/pagination";
import { AllocationService } from "../allocation/allocation.service";
import { PolicyService } from "../authorization/policy.service";
import { PrismaService } from "../prisma/prisma.service";
import {
  TenantContextService,
  TenantContextValue,
} from "../tenant/tenant-context.service";
import { IntakeRequestListQueryDto } from "./dto/intake-request.dto";
import {
  ConvertLeadToTenantDto,
  IntakeWorkspaceQueryDto,
  IntakeWorkspaceTab,
} from "./dto/intake-workspace.dto";
import {
  GoogleSheetsService,
  googleSheetsFailureReason,
} from "./google-sheets.service";
import { INTAKE_NOTIFICATION_QUEUE } from "./intake.constants";
import { NotificationsService } from "../communications/notifications.service";
import { notificationKey } from "../communications/domain/idempotency";
import { formatIstDate } from "../communications/domain/format";
import { WHATSAPP_TEMPLATES } from "../communications/domain/whatsapp-templates";
import {
  NotificationChannel,
  NotificationType,
} from "../prisma/generated-prisma";

const SHEET_COLUMNS = [
  "Timestamp",
  "First name",
  "Last name",
  "Phone",
  "Email",
  "Expected move-in date",
  "Expected move-out date",
  "Government ID",
  "Notes",
] as const;

const REQUIRED_COLUMNS = [
  "Timestamp",
  "First name",
  "Last name",
  "Phone",
  "Email",
  "Expected move-in date",
  "Expected move-out date",
  "Government ID",
] as const;

const HEADER_ALIASES = {
  Timestamp: ["Timestamp"],
  "First name": ["First name"],
  "Last name": ["Last name"],
  Phone: ["Phone"],
  Email: ["Email"],
  "Expected move-in date": ["Expected move-in date"],
  "Expected move-out date": ["Expected move-out date", "Move-out date"],
  "Government ID": ["Government ID", "ID proof"],
  Notes: ["Notes"],
} as const satisfies Record<(typeof SHEET_COLUMNS)[number], readonly string[]>;

type IntakeRow = {
  sheetRowKey: string;
  rawData: Record<(typeof SHEET_COLUMNS)[number], string>;
  validationErrors: string[];
};

interface IntakeProperty {
  id: string;
  organizationId: string;
  googleSheetUrl: string;
  notificationEmail?: string | null;
}

@Injectable()
export class IntakeService {
  private readonly logger = new Logger(IntakeService.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly tenantContext: TenantContextService,
    private readonly policy: PolicyService,
    private readonly sheets: GoogleSheetsService,
    private readonly allocations: AllocationService,
    @InjectQueue(INTAKE_NOTIFICATION_QUEUE)
    private readonly notificationQueue: Queue,
    private readonly email: EmailVerificationService,
    @Optional() private readonly notifications?: NotificationsService,
  ) {}

  isSheetPollingConfigured(): boolean {
    return this.sheets.isConfigured();
  }

  async pollConfiguredProperties(): Promise<number> {
    if (!this.sheets.isConfigured()) {
      throw new Error(
        "Google Sheets polling requires GOOGLE_SERVICE_ACCOUNT_EMAIL and GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY",
      );
    }

    const properties = await this.prisma.property.findMany({
      where: { isActive: true, googleSheetUrl: { not: null } },
      select: {
        id: true,
        organizationId: true,
        googleSheetUrl: true,
        notificationEmail: true,
      },
      orderBy: [{ organizationId: "asc" }, { id: "asc" }],
    });

    let imported = 0;
    for (const property of properties) {
      if (!property.googleSheetUrl) continue;
      try {
        imported += await this.syncProperty({
          ...property,
          googleSheetUrl: property.googleSheetUrl,
        });
      } catch (error) {
        if (!(error instanceof AppException)) throw error;
      }
    }
    return imported;
  }

  async syncProperty(
    property: IntakeProperty,
    actorUserId?: string,
  ): Promise<number> {
    const syncedAt = new Date();
    let rowCount = 0;
    let stage: "read" | "validate" | "save" = "read";
    try {
      const sheet = await this.sheets.readRows(property.googleSheetUrl);
      const rows = sheet.rows;
      stage = "validate";
      rowCount = Math.max(0, rows.length - 1);
      const intakeRows = mapSheetRows(rows, sheet.locale);
      stage = "save";
      const importResult =
        intakeRows.length === 0
          ? { count: 0, validIds: [] as string[] }
          : await this.prisma.$transaction(async (transaction) => {
              const existing = await transaction.intakeRequest.findMany({
                where: {
                  organizationId: property.organizationId,
                  propertyId: property.id,
                  sheetRowKey: { in: intakeRows.map((row) => row.sheetRowKey) },
                  status: IntakeRequestStatus.PENDING,
                },
                select: {
                  id: true,
                  sheetRowKey: true,
                  rawData: true,
                  validationErrors: true,
                },
              });
              const existingByKey = new Map(
                existing.map(
                  (request) => [request.sheetRowKey, request] as const,
                ),
              );
              const updatedRequests: Array<{
                id: string;
                sheetRowKey: string;
                invalid: boolean;
              }> = [];
              for (const row of intakeRows) {
                const current = existingByKey.get(row.sheetRowKey);
                if (!current || sameImportedRow(current, row)) continue;
                const updated = await transaction.intakeRequest.updateMany({
                  where: {
                    id: current.id,
                    organizationId: property.organizationId,
                    propertyId: property.id,
                    sheetRowKey: row.sheetRowKey,
                    status: IntakeRequestStatus.PENDING,
                  },
                  data: {
                    rawData: row.rawData,
                    validationErrors: row.validationErrors,
                  },
                });
                if (updated.count === 1) {
                  updatedRequests.push({
                    id: current.id,
                    sheetRowKey: row.sheetRowKey,
                    invalid: row.validationErrors.length > 0,
                  });
                }
              }

              const created =
                await transaction.intakeRequest.createManyAndReturn({
                  data: intakeRows.map((row) => ({
                    organizationId: property.organizationId,
                    propertyId: property.id,
                    sheetRowKey: row.sheetRowKey,
                    rawData: row.rawData,
                    validationErrors: row.validationErrors,
                  })),
                  skipDuplicates: true,
                  select: {
                    id: true,
                    organizationId: true,
                    propertyId: true,
                    sheetRowKey: true,
                    validationErrors: true,
                  },
                });

              const auditEvents = [
                ...created.map((request) => ({
                  organizationId: request.organizationId,
                  propertyId: request.propertyId,
                  action: "intake.imported",
                  entityType: "IntakeRequest",
                  entityId: request.id,
                  metadata: {
                    sheetRowKey: request.sheetRowKey,
                    invalid: request.validationErrors.length > 0,
                  },
                })),
                ...updatedRequests.map((request) => ({
                  organizationId: property.organizationId,
                  propertyId: property.id,
                  action: "intake.updated",
                  entityType: "IntakeRequest",
                  entityId: request.id,
                  metadata: {
                    sheetRowKey: request.sheetRowKey,
                    invalid: request.invalid,
                  },
                })),
              ];
              if (auditEvents.length > 0) {
                await transaction.auditEvent.createMany({
                  data: auditEvents,
                });
              }
              return {
                count: created.length,
                validIds: created
                  .filter((request) => request.validationErrors.length === 0)
                  .map((request) => request.id),
              };
            });
      await this.prisma.property.updateMany({
        where: {
          id: property.id,
          organizationId: property.organizationId,
        },
        data: {
          intakeLastSyncAt: syncedAt,
          intakeLastSyncRowCount: rowCount,
          intakeLastSyncError: null,
        },
      });
      await this.queueNewIntakeNotifications(
        property.notificationEmail,
        importResult.validIds,
      );
      await this.auditSync(property, actorUserId, "intake.sync.completed", {
        importedCount: importResult.count,
        rowCount,
      });
      return importResult.count;
    } catch (error) {
      const reason =
        stage === "save"
          ? "database write failed while saving intake rows"
          : safeSheetSyncError(error);
      this.logger.error(
        `Google Sheets intake sync failed for property ${property.id}: ${reason}`,
      );
      try {
        await this.prisma.property.updateMany({
          where: {
            id: property.id,
            organizationId: property.organizationId,
          },
          data: {
            intakeLastSyncAt: syncedAt,
            intakeLastSyncRowCount: rowCount,
            intakeLastSyncError: reason,
          },
        });
      } catch (statusError) {
        this.logger.error(
          `Could not persist intake sync status for property ${property.id}`,
          statusError instanceof Error ? statusError.stack : undefined,
        );
      }
      await this.auditSync(property, actorUserId, "intake.sync.failed", {
        reason,
        rowCount,
      });
      throw new AppException(
        HttpStatus.BAD_GATEWAY,
        AppErrorCode.INTAKE_SYNC_FAILED,
        reason,
      );
    }
  }

  async sendMoveOutReminders(): Promise<number> {
    const now = new Date();
    const indiaNow = new Date(now.getTime() + 5.5 * 60 * 60 * 1000);
    const targetStart = new Date(
      Date.UTC(
        indiaNow.getUTCFullYear(),
        indiaNow.getUTCMonth(),
        indiaNow.getUTCDate() + 2,
      ),
    );
    const targetEnd = new Date(targetStart);
    targetEnd.setUTCDate(targetEnd.getUTCDate() + 1);
    const allocations = await this.prisma.allocation.findMany({
      where: {
        status: "ACTIVE",
        moveOutReminderSentAt: null,
        expectedMoveOutDate: { gte: targetStart, lt: targetEnd },
      },
      select: {
        id: true,
        tenant: {
          select: {
            email: true,
            property: {
              select: { notificationEmail: true },
            },
          },
        },
      },
    });
    let queued = 0;
    for (const allocation of allocations) {
      const recipients = [
        allocation.tenant.email,
        allocation.tenant.property?.notificationEmail,
      ].filter(
        (value): value is string =>
          typeof value === "string" && value.trim().length > 0,
      );
      if (recipients.length === 0) continue;
      try {
        await this.notificationQueue.add(
          "move.out.reminder",
          { allocationId: allocation.id, recipients },
          {
            jobId: `move-out-reminder-${allocation.id}`,
            attempts: 3,
            backoff: { type: "exponential", delay: 30_000 },
            removeOnComplete: 100,
            removeOnFail: 100,
          },
        );
        queued++;
      } catch (error) {
        this.logger.error(
          `Could not queue move-out reminder for allocation ${allocation.id}`,
          error instanceof Error ? error.stack : undefined,
        );
      }
    }
    return queued;
  }

  async syncNow(propertyId: string, actorUserId: string) {
    const context = await this.requirePermission(
      actorUserId,
      "intake.review",
      propertyId,
    );
    const property = await this.prisma.property.findFirst({
      where: {
        id: propertyId,
        organizationId: context.organizationId,
        isActive: true,
        googleSheetUrl: { not: null },
      },
      select: {
        id: true,
        organizationId: true,
        googleSheetUrl: true,
        notificationEmail: true,
      },
    });
    if (!property?.googleSheetUrl) {
      await this.prisma.auditEvent.create({
        data: {
          organizationId: context.organizationId,
          propertyId,
          actorUserId,
          action: "intake.sync.failed",
          entityType: "Property",
          entityId: propertyId,
          reason:
            "Set a Google Sheet URL for this active property before syncing",
        },
      });
      throw new AppException(
        HttpStatus.BAD_REQUEST,
        AppErrorCode.INTAKE_SYNC_FAILED,
        "Set a Google Sheet URL for this active property before syncing",
      );
    }

    const imported = await this.syncProperty(
      { ...property, googleSheetUrl: property.googleSheetUrl },
      actorUserId,
    );
    const syncStatus = await this.prisma.property.findFirstOrThrow({
      where: { id: property.id, organizationId: context.organizationId },
      select: {
        intakeLastSyncAt: true,
        intakeLastSyncRowCount: true,
        intakeLastSyncError: true,
      },
    });
    return { importedCount: imported, ...syncStatus };
  }

  private async auditSync(
    property: IntakeProperty,
    actorUserId: string | undefined,
    action: "intake.sync.completed" | "intake.sync.failed",
    metadata: {
      importedCount?: number;
      rowCount: number;
      reason?: string;
    },
  ): Promise<void> {
    try {
      await this.prisma.auditEvent.create({
        data: {
          organizationId: property.organizationId,
          propertyId: property.id,
          actorUserId,
          action,
          entityType: "Property",
          entityId: property.id,
          ...(action === "intake.sync.failed"
            ? { reason: metadata.reason }
            : { metadata }),
        },
      });
    } catch (error) {
      this.logger.error(
        `Could not write ${action} audit event for property ${property.id}`,
        error instanceof Error ? error.stack : undefined,
      );
    }
  }

  async list(
    propertyId: string,
    query: IntakeRequestListQueryDto,
    actorUserId: string,
  ) {
    const context = await this.requirePermission(
      actorUserId,
      "intake.read",
      propertyId,
    );
    const where: Prisma.IntakeRequestWhereInput = {
      organizationId: context.organizationId,
      propertyId,
      status: IntakeRequestStatus.PENDING,
    };
    const page = await paginate(
      query.page,
      query.limit,
      (skip, take) =>
        this.prisma.intakeRequest.findMany({
          where,
          orderBy: [{ createdAt: "asc" }, { id: "asc" }],
          skip,
          take,
        }),
      () => this.prisma.intakeRequest.count({ where }),
    );
    return {
      ...page,
      data: page.data.map((request) => ({
        ...request,
        rawData: omitGovernmentIdDocument(request.rawData),
      })),
    };
  }

  async get(propertyId: string, intakeRequestId: string, actorUserId: string) {
    const context = await this.requirePermission(
      actorUserId,
      "intake.read",
      propertyId,
    );
    const request = await this.prisma.intakeRequest.findFirst({
      where: {
        id: intakeRequestId,
        organizationId: context.organizationId,
        propertyId,
      },
    });
    if (!request) throw this.notFound();
    return {
      ...request,
      rawData: omitGovernmentIdDocument(request.rawData),
    };
  }

  async workspaceSummary(propertyId: string, actorUserId: string) {
    const context = await this.requirePermission(
      actorUserId,
      "lead.manage",
      propertyId,
    );
    await this.requirePermission(actorUserId, "intake.read", propertyId);
    const leadScope: Prisma.LeadWhereInput = {
      organizationId: context.organizationId,
      propertyId,
    };
    const requestScope: Prisma.IntakeRequestWhereInput = {
      organizationId: context.organizationId,
      propertyId,
    };
    const tenantConversionScope: Prisma.TenantWhereInput = {
      organizationId: context.organizationId,
      OR: [
        {
          leadsConverted: {
            some: {
              organizationId: context.organizationId,
              propertyId,
              status: LeadStatus.CONVERTED,
            },
          },
        },
        {
          intakeRequests: {
            some: {
              organizationId: context.organizationId,
              propertyId,
              status: IntakeRequestStatus.APPROVED,
            },
          },
        },
      ],
    };

    const now = new Date();
    const currentPeriodStart = new Date(
      now.getTime() - 30 * 24 * 60 * 60 * 1000,
    );
    const previousPeriodStart = new Date(
      currentPeriodStart.getTime() - 30 * 24 * 60 * 60 * 1000,
    );
    const sixMonthStart = new Date(
      Date.UTC(now.getUTCFullYear(), now.getUTCMonth() - 5, 1),
    );
    const [
      enquiries,
      applications,
      shortlisted,
      followUps,
      converted,
      sources,
      trendRows,
      currentEnquiries,
      previousEnquiries,
      currentApplications,
      previousApplications,
      currentShortlisted,
      previousShortlisted,
      currentFollowUps,
      previousFollowUps,
      currentConversions,
      previousConversions,
    ] = await Promise.all([
      this.prisma.lead.count({ where: leadScope }),
      this.prisma.intakeRequest.count({ where: requestScope }),
      this.prisma.lead.count({
        where: { ...leadScope, status: LeadStatus.QUALIFIED },
      }),
      this.prisma.lead.count({
        where: { ...leadScope, followUpAt: { not: null } },
      }),
      this.prisma.tenant.count({ where: tenantConversionScope }),
      this.prisma.lead.groupBy({
        by: ["source"],
        where: leadScope,
        _count: { _all: true },
      }),
      this.prisma.lead.findMany({
        where: { ...leadScope, createdAt: { gte: sixMonthStart } },
        select: { createdAt: true },
      }),
      this.prisma.lead.count({
        where: {
          ...leadScope,
          createdAt: { gte: currentPeriodStart, lte: now },
        },
      }),
      this.prisma.lead.count({
        where: {
          ...leadScope,
          createdAt: { gte: previousPeriodStart, lt: currentPeriodStart },
        },
      }),
      this.prisma.intakeRequest.count({
        where: {
          ...requestScope,
          createdAt: { gte: currentPeriodStart, lte: now },
        },
      }),
      this.prisma.intakeRequest.count({
        where: {
          ...requestScope,
          createdAt: { gte: previousPeriodStart, lt: currentPeriodStart },
        },
      }),
      this.prisma.lead.count({
        where: {
          ...leadScope,
          status: LeadStatus.QUALIFIED,
          createdAt: { gte: currentPeriodStart, lte: now },
        },
      }),
      this.prisma.lead.count({
        where: {
          ...leadScope,
          status: LeadStatus.QUALIFIED,
          createdAt: { gte: previousPeriodStart, lt: currentPeriodStart },
        },
      }),
      this.prisma.lead.count({
        where: {
          ...leadScope,
          followUpAt: { gte: currentPeriodStart, lte: now },
        },
      }),
      this.prisma.lead.count({
        where: {
          ...leadScope,
          followUpAt: { gte: previousPeriodStart, lt: currentPeriodStart },
        },
      }),
      this.prisma.tenant.count({
        where: {
          ...tenantConversionScope,
          createdAt: { gte: currentPeriodStart, lte: now },
        },
      }),
      this.prisma.tenant.count({
        where: {
          ...tenantConversionScope,
          createdAt: { gte: previousPeriodStart, lt: currentPeriodStart },
        },
      }),
    ]);

    const monthCounts = new Map<string, number>();
    for (const row of trendRows) {
      const month = `${row.createdAt.getUTCFullYear()}-${String(
        row.createdAt.getUTCMonth() + 1,
      ).padStart(2, "0")}`;
      monthCounts.set(month, (monthCounts.get(month) ?? 0) + 1);
    }
    const trend = Array.from({ length: 6 }, (_, index) => {
      const date = new Date(
        Date.UTC(now.getUTCFullYear(), now.getUTCMonth() - 5 + index, 1),
      );
      const key = `${date.getUTCFullYear()}-${String(
        date.getUTCMonth() + 1,
      ).padStart(2, "0")}`;
      return {
        month: date.toLocaleString("en", { month: "short", timeZone: "UTC" }),
        count: monthCounts.get(key) ?? 0,
      };
    });

    const sourceCounts = new Map<string, number>();
    for (const { source, _count } of sources) {
      const name = source ?? "Other";
      sourceCounts.set(name, (sourceCounts.get(name) ?? 0) + _count._all);
    }
    sourceCounts.set(
      "Google Form",
      (sourceCounts.get("Google Form") ?? 0) + applications,
    );

    return {
      enquiries,
      applications,
      shortlisted,
      converted,
      followUps,
      trends: {
        enquiries: trendMetric(currentEnquiries, previousEnquiries),
        applications: trendMetric(currentApplications, previousApplications),
        shortlisted: trendMetric(currentShortlisted, previousShortlisted),
        converted: trendMetric(currentConversions, previousConversions),
        followUps: trendMetric(currentFollowUps, previousFollowUps),
      },
      pipeline: { enquiries, applications, shortlisted, converted },
      trend,
      sources: Array.from(sourceCounts, ([source, count]) => ({
        source,
        count,
      })).sort((first, second) => second.count - first.count),
    };
  }

  async workspaceRecords(
    propertyId: string,
    query: IntakeWorkspaceQueryDto,
    actorUserId: string,
  ) {
    if (query.tab === IntakeWorkspaceTab.APPLICATIONS) {
      const context = await this.requirePermission(
        actorUserId,
        "intake.read",
        propertyId,
      );
      return this.applicationWorkspaceRecords(context, propertyId, query);
    }

    const context = await this.requirePermission(
      actorUserId,
      "lead.manage",
      propertyId,
    );
    if (query.tab === IntakeWorkspaceTab.CONVERTED) {
      await this.requirePermission(actorUserId, "intake.read", propertyId);
      return this.convertedWorkspaceRecords(context, propertyId, query);
    }
    return this.leadWorkspaceRecords(context, propertyId, query);
  }

  async convertLeadToTenant(
    propertyId: string,
    leadId: string,
    input: ConvertLeadToTenantDto,
    actorUserId: string,
  ) {
    const context = await this.requirePermission(
      actorUserId,
      "lead.manage",
      propertyId,
    );
    try {
      return await this.prisma.$transaction(
        async (transaction) => {
          const lead = await transaction.lead.findFirst({
            where: {
              id: leadId,
              organizationId: context.organizationId,
              propertyId,
            },
            select: {
              id: true,
              name: true,
              email: true,
              phone: true,
              status: true,
              convertedTenantId: true,
            },
          });
          if (!lead) throw this.notFound();
          if (lead.convertedTenantId) {
            const tenant = await transaction.tenant.findFirst({
              where: {
                id: lead.convertedTenantId,
                organizationId: context.organizationId,
              },
            });
            if (!tenant) throw this.notFound();
            return { tenant, allocation: null, alreadyConverted: true };
          }

          await this.ensureNoDuplicateTenant(
            transaction,
            context.organizationId,
            lead.email,
            lead.phone,
          );
          const nameParts = lead.name.trim().split(/\s+/);
          const tenant = await transaction.tenant.create({
            data: {
              organizationId: context.organizationId,
              propertyId,
              firstName: nameParts.shift() ?? lead.name,
              lastName: nameParts.join(" "),
              email: lead.email?.trim().toLowerCase() ?? null,
              phone: lead.phone?.trim() ?? null,
            },
          });
          const allocation = await this.allocations.createForIntake(
            transaction,
            { tenantId: tenant.id, bedId: input.bedId },
            actorUserId,
            propertyId,
            new Date(input.moveInDate),
          );
          const updated = await transaction.lead.updateMany({
            where: {
              id: leadId,
              organizationId: context.organizationId,
              propertyId,
              status: lead.status,
              convertedTenantId: null,
            },
            data: {
              status: LeadStatus.CONVERTED,
              convertedTenantId: tenant.id,
            },
          });
          if (updated.count !== 1) throw this.reviewConflict();
          await transaction.auditEvent.create({
            data: {
              organizationId: context.organizationId,
              propertyId,
              actorUserId,
              action: "lead.converted",
              entityType: "Lead",
              entityId: leadId,
              metadata: {
                tenantId: tenant.id,
                allocationId: allocation.id,
                bedId: input.bedId,
              },
            },
          });
          return { tenant, allocation, alreadyConverted: false };
        },
        { isolationLevel: Prisma.TransactionIsolationLevel.Serializable },
      );
    } catch (error) {
      this.throwConcurrentConversionConflict(error);
    }
  }

  private async leadWorkspaceRecords(
    context: TenantContextValue,
    propertyId: string,
    query: IntakeWorkspaceQueryDto,
  ) {
    const search = query.search?.trim();
    const dateTo = query.dateTo ? new Date(query.dateTo) : undefined;
    if (dateTo) dateTo.setDate(dateTo.getDate() + 1);
    const allowedLeadStatus =
      query.status &&
      Object.values(LeadStatus).includes(query.status as LeadStatus)
        ? (query.status as LeadStatus)
        : undefined;
    const statusDoesNotMatch =
      query.status !== undefined && allowedLeadStatus === undefined;
    const forcedStatus =
      query.tab === IntakeWorkspaceTab.SHORTLISTED
        ? LeadStatus.QUALIFIED
        : query.tab === IntakeWorkspaceTab.CONVERTED
          ? LeadStatus.CONVERTED
          : undefined;
    const where: Prisma.LeadWhereInput = {
      organizationId: context.organizationId,
      propertyId,
      ...(statusDoesNotMatch
        ? { id: { in: [] } }
        : forcedStatus &&
            allowedLeadStatus &&
            forcedStatus !== allowedLeadStatus
          ? { id: { in: [] } }
          : forcedStatus
            ? { status: forcedStatus }
            : allowedLeadStatus
              ? { status: allowedLeadStatus }
              : {}),
      ...(query.tab === IntakeWorkspaceTab.FOLLOW_UPS
        ? { followUpAt: { not: null } }
        : {}),
      ...(query.tab === IntakeWorkspaceTab.CONVERTED
        ? { convertedTenantId: { not: null } }
        : {}),
      ...(query.source ? { source: query.source } : {}),
      ...(query.dateFrom || dateTo
        ? {
            createdAt: {
              ...(query.dateFrom ? { gte: new Date(query.dateFrom) } : {}),
              ...(dateTo ? { lt: dateTo } : {}),
            },
          }
        : {}),
      ...(search
        ? {
            OR: [
              { name: { contains: search, mode: "insensitive" } },
              { email: { contains: search, mode: "insensitive" } },
              { phone: { contains: search } },
              { requirement: { contains: search, mode: "insensitive" } },
            ],
          }
        : {}),
    };
    const page = await paginate(
      query.page,
      query.limit,
      (skip, take) =>
        this.prisma.lead.findMany({
          where,
          include: {
            property: { select: { id: true, name: true } },
            convertedTenant: { select: { id: true } },
          },
          orderBy: [{ createdAt: "desc" }, { id: "asc" }],
          skip,
          take,
        }),
      () => this.prisma.lead.count({ where }),
    );
    return {
      ...page,
      data: page.data.map((lead) => ({
        id: lead.id,
        kind: "LEAD",
        name: lead.name,
        email: lead.email,
        phone: lead.phone,
        propertyId: lead.propertyId,
        property: lead.property,
        requirement: lead.requirement,
        source: lead.source ?? "Other",
        status: lead.status,
        followUpAt: lead.followUpAt,
        createdAt: lead.createdAt,
        tenantId: lead.convertedTenantId,
      })),
    };
  }

  private async applicationWorkspaceRecords(
    context: TenantContextValue,
    propertyId: string,
    query: IntakeWorkspaceQueryDto,
  ) {
    const search = query.search?.trim();
    const dateTo = query.dateTo ? new Date(query.dateTo) : undefined;
    if (dateTo) dateTo.setDate(dateTo.getDate() + 1);
    const requestStatus =
      query.status &&
      Object.values(IntakeRequestStatus).includes(
        query.status as IntakeRequestStatus,
      )
        ? (query.status as IntakeRequestStatus)
        : undefined;
    const statusDoesNotMatch =
      query.status !== undefined && requestStatus === undefined;
    const forcedStatus =
      query.tab === IntakeWorkspaceTab.CONVERTED
        ? IntakeRequestStatus.APPROVED
        : undefined;
    const sourceDoesNotMatch =
      query.source !== undefined && query.source !== "Google Form";
    const where: Prisma.IntakeRequestWhereInput = {
      organizationId: context.organizationId,
      propertyId,
      ...(statusDoesNotMatch || sourceDoesNotMatch
        ? { id: { in: [] } }
        : forcedStatus && requestStatus && forcedStatus !== requestStatus
          ? { id: { in: [] } }
          : forcedStatus
            ? { status: forcedStatus }
            : requestStatus
              ? { status: requestStatus }
              : {}),
      ...(query.dateFrom || dateTo
        ? {
            createdAt: {
              ...(query.dateFrom ? { gte: new Date(query.dateFrom) } : {}),
              ...(dateTo ? { lt: dateTo } : {}),
            },
          }
        : {}),
      ...(search
        ? {
            OR: [
              ...["First name", "Last name", "Email", "Phone"].map((key) => ({
                rawData: {
                  path: [key],
                  string_contains: search,
                  mode: "insensitive" as const,
                },
              })),
            ],
          }
        : {}),
    };
    const page = await paginate(
      query.page,
      query.limit,
      (skip, take) =>
        this.prisma.intakeRequest.findMany({
          where,
          include: {
            property: { select: { id: true, name: true } },
            tenant: { select: { id: true } },
          },
          orderBy: [{ createdAt: "desc" }, { id: "asc" }],
          skip,
          take,
        }),
      () => this.prisma.intakeRequest.count({ where }),
    );
    return {
      ...page,
      data: page.data.map((request) => {
        const rawData = intakeRawData(request.rawData);
        return {
          id: request.id,
          kind: "APPLICATION",
          name: `${rawData["First name"]} ${rawData["Last name"]}`.trim(),
          email: rawData.Email,
          phone: rawData.Phone,
          propertyId: request.propertyId,
          property: request.property,
          requirement: rawData.Notes,
          source: "Google Form",
          status: request.status,
          followUpAt: null,
          createdAt: request.createdAt,
          tenantId: request.tenantId,
          rawData: omitGovernmentIdDocument(rawData),
          validationErrors: request.validationErrors,
          rejectionReason: request.rejectionReason,
        };
      }),
    };
  }

  private async convertedWorkspaceRecords(
    context: TenantContextValue,
    propertyId: string,
    query: IntakeWorkspaceQueryDto,
  ) {
    const offset = (query.page - 1) * query.limit;
    const fetchLimit = offset + query.limit;
    const [leads, applications, total] = await Promise.all([
      this.leadWorkspaceRecords(context, propertyId, {
        ...query,
        tab: IntakeWorkspaceTab.CONVERTED,
        page: 1,
        limit: fetchLimit,
        status:
          query.status === LeadStatus.CONVERTED ? query.status : undefined,
      }),
      this.applicationWorkspaceRecords(context, propertyId, {
        ...query,
        tab: IntakeWorkspaceTab.CONVERTED,
        page: 1,
        limit: fetchLimit,
        status:
          query.status === IntakeRequestStatus.APPROVED
            ? query.status
            : undefined,
      }),
      this.countConvertedTenants(context, propertyId, query),
    ]);
    const records = new Map<string, Record<string, unknown>>();
    for (const record of [...leads.data, ...applications.data]) {
      const tenantId = record.tenantId?.toString();
      if (tenantId && !records.has(tenantId)) {
        records.set(tenantId, {
          ...record,
          kind: "CONVERTED",
          origin: record.kind === "LEAD" ? "ENQUIRY" : "APPLICATION",
        });
      }
    }
    const sorted = [...records.values()].sort(
      (first, second) =>
        new Date(second.createdAt as string).getTime() -
        new Date(first.createdAt as string).getTime(),
    );
    return {
      data: sorted.slice(offset, offset + query.limit),
      page: query.page,
      limit: query.limit,
      total,
      totalPages: Math.ceil(total / query.limit),
    };
  }

  private countConvertedTenants(
    context: TenantContextValue,
    propertyId: string,
    query: IntakeWorkspaceQueryDto,
  ) {
    const dateTo = query.dateTo ? new Date(query.dateTo) : undefined;
    if (dateTo) dateTo.setDate(dateTo.getDate() + 1);
    const createdAt =
      query.dateFrom || dateTo
        ? {
            ...(query.dateFrom ? { gte: new Date(query.dateFrom) } : {}),
            ...(dateTo ? { lt: dateTo } : {}),
          }
        : undefined;
    const search = query.search?.trim();
    const leadBranches: Prisma.TenantWhereInput[] = [];
    const applicationBranches: Prisma.TenantWhereInput[] = [];
    if (!query.status || query.status === LeadStatus.CONVERTED) {
      leadBranches.push({
        leadsConverted: {
          some: {
            organizationId: context.organizationId,
            propertyId,
            status: LeadStatus.CONVERTED,
            ...(query.source ? { source: query.source } : {}),
            ...(createdAt ? { createdAt } : {}),
            ...(search
              ? {
                  OR: [
                    { name: { contains: search, mode: "insensitive" } },
                    { email: { contains: search, mode: "insensitive" } },
                    { phone: { contains: search } },
                    {
                      requirement: {
                        contains: search,
                        mode: "insensitive",
                      },
                    },
                  ],
                }
              : {}),
          },
        },
      });
    }
    if (
      (!query.status || query.status === IntakeRequestStatus.APPROVED) &&
      (!query.source || query.source === "Google Form")
    ) {
      applicationBranches.push({
        intakeRequests: {
          some: {
            organizationId: context.organizationId,
            propertyId,
            status: IntakeRequestStatus.APPROVED,
            ...(createdAt ? { createdAt } : {}),
            ...(search
              ? {
                  OR: [
                    ...["First name", "Last name", "Email", "Phone"].map(
                      (key) => ({
                        rawData: {
                          path: [key],
                          string_contains: search,
                          mode: "insensitive" as const,
                        },
                      }),
                    ),
                  ],
                }
              : {}),
          },
        },
      });
    }
    if (leadBranches.length === 0 && applicationBranches.length === 0) {
      return Promise.resolve(0);
    }
    return this.prisma.tenant.count({
      where: {
        organizationId: context.organizationId,
        OR: [...leadBranches, ...applicationBranches],
      },
    });
  }

  async approve(
    propertyId: string,
    intakeRequestId: string,
    bedId: string,
    actorUserId: string,
  ) {
    const context = await this.requirePermission(
      actorUserId,
      "intake.review",
      propertyId,
    );
    let result: Awaited<ReturnType<IntakeService["approveTransaction"]>>;
    try {
      result = await this.approveTransaction(
        context,
        propertyId,
        intakeRequestId,
        bedId,
        actorUserId,
      );
    } catch (error) {
      this.throwConcurrentConversionConflict(error);
    }
    const notificationQueued = await this.queueReviewNotification(
      "intake.approved",
      intakeRequestId,
      result.tenant.email ?? "",
    );
    await this.enqueueIntakeNotifications(
      context.organizationId,
      propertyId,
      result,
    );
    return { ...result, notificationQueued };
  }

  private async enqueueIntakeNotifications(
    organizationId: string,
    propertyId: string,
    result: {
      tenant: { id: string; email: string | null; phone: string | null };
      allocation: {
        id: string;
        startedAt: Date;
        expectedMoveOutDate: Date | null;
        isFirstAllocation: boolean;
        rentInvoiceId: string;
      };
    },
  ): Promise<void> {
    if (!this.notifications) return;
    try {
      const [allocation, organization] = await Promise.all([
        this.prisma.allocation.findFirst({
          where: {
            id: result.allocation.id,
            organizationId,
          },
          select: {
            tenant: {
              select: { firstName: true, lastName: true },
            },
            bed: {
              select: {
                name: true,
                room: {
                  select: {
                    name: true,
                    floor: {
                      select: {
                        building: {
                          select: {
                            property: { select: { name: true } },
                          },
                        },
                      },
                    },
                  },
                },
              },
            },
          },
        }),
        this.prisma.organization.findFirst({
          where: { id: organizationId },
          select: { name: true },
        }),
      ]);
      if (!allocation || !organization) return;
      const tenantName =
        `${allocation.tenant.firstName} ${allocation.tenant.lastName}`.trim();
      const propertyName = allocation.bed.room.floor.building.property.name;
      const params = {
        tenantName,
        propertyName,
        businessName: organization.name,
      };
      const enqueue = async (
        input: Parameters<NotificationsService["enqueue"]>[0],
      ) => {
        try {
          await this.notifications!.enqueue(input);
        } catch {
          return;
        }
      };
      if (result.allocation.isFirstAllocation && result.tenant.email) {
        await enqueue({
          organizationId,
          propertyId,
          tenantId: result.tenant.id,
          allocationId: result.allocation.id,
          channel: NotificationChannel.EMAIL,
          type: NotificationType.TENANT_WELCOME,
          idempotencyKey: notificationKey.tenantWelcome(
            "EMAIL",
            result.tenant.id,
          ),
          payload: {
            recipient: result.tenant.email,
            templateName: "tenant-welcome",
            params: {
              ...params,
              roomName: allocation.bed.room.name,
              bedName: allocation.bed.name,
              moveInDate: formatIstDate(result.allocation.startedAt),
              expectedMoveOutDate: result.allocation.expectedMoveOutDate
                ? formatIstDate(result.allocation.expectedMoveOutDate)
                : null,
            },
          },
        });
      }
      if (result.allocation.isFirstAllocation && result.tenant.phone) {
        await enqueue({
          organizationId,
          propertyId,
          tenantId: result.tenant.id,
          allocationId: result.allocation.id,
          channel: NotificationChannel.WHATSAPP,
          type: NotificationType.TENANT_WELCOME,
          idempotencyKey: notificationKey.tenantWelcome(
            "WHATSAPP",
            result.tenant.id,
          ),
          payload: {
            recipient: result.tenant.phone,
            templateName: WHATSAPP_TEMPLATES.TENANT_WELCOME.name,
            params: {
              tenantName,
              propertyName,
              roomName: allocation.bed.room.name,
              bedName: allocation.bed.name,
              moveInDate: formatIstDate(result.allocation.startedAt),
            },
          },
        });
      }
      if (result.tenant.email) {
        await enqueue({
          organizationId,
          propertyId,
          tenantId: result.tenant.id,
          invoiceId: result.allocation.rentInvoiceId,
          allocationId: result.allocation.id,
          channel: NotificationChannel.EMAIL,
          type: NotificationType.RENT_INVOICE,
          idempotencyKey: notificationKey.rentInvoice(
            result.allocation.rentInvoiceId,
          ),
          payload: {
            recipient: result.tenant.email,
            templateName: "rent-invoice",
            params,
          },
        });
      }
    } catch {
      return;
    }
  }

  private async approveTransaction(
    context: TenantContextValue,
    propertyId: string,
    intakeRequestId: string,
    bedId: string,
    actorUserId: string,
  ) {
    return this.prisma.$transaction(
      async (transaction) => {
        const request = await transaction.intakeRequest.findFirst({
          where: {
            id: intakeRequestId,
            organizationId: context.organizationId,
            propertyId,
            status: IntakeRequestStatus.PENDING,
          },
        });
        if (!request) throw this.notFound();
        if (request.validationErrors.length > 0) {
          throw new AppException(
            HttpStatus.BAD_REQUEST,
            AppErrorCode.VALIDATION_FAILED,
            "Correct the invalid intake data before approving it",
          );
        }

        const rawData = intakeRawData(request.rawData);
        const expectedMoveIn = parseSheetDate(rawData["Expected move-in date"]);
        const expectedMoveOut = parseSheetDate(
          rawData["Expected move-out date"],
        );
        if (!expectedMoveIn) {
          throw new AppException(
            HttpStatus.BAD_REQUEST,
            AppErrorCode.VALIDATION_FAILED,
            "The expected move-in date is invalid",
          );
        }
        if (!expectedMoveOut || expectedMoveOut <= expectedMoveIn) {
          throw new AppException(
            HttpStatus.BAD_REQUEST,
            AppErrorCode.VALIDATION_FAILED,
            "The expected move-out date is invalid",
          );
        }
        if (!isGoogleDriveDocumentUrl(rawData["Government ID"])) {
          throw new AppException(
            HttpStatus.BAD_REQUEST,
            AppErrorCode.VALIDATION_FAILED,
            "The Government ID document link is invalid",
          );
        }

        if (request.tenantId) throw this.reviewConflict();
        await this.ensureNoDuplicateTenant(
          transaction,
          context.organizationId,
          rawData.Email,
          rawData.Phone,
        );
        const tenant = await transaction.tenant.create({
          data: {
            organizationId: context.organizationId,
            propertyId,
            firstName: rawData["First name"],
            lastName: rawData["Last name"],
            phone: rawData.Phone,
            email: rawData.Email.toLowerCase(),
            governmentIdDocumentUrl: rawData["Government ID"],
          },
          select: {
            id: true,
            firstName: true,
            lastName: true,
            phone: true,
            email: true,
            governmentIdDocumentUrl: true,
          },
        });

        const allocation = await this.allocations.createForIntake(
          transaction,
          { tenantId: tenant.id, bedId },
          actorUserId,
          propertyId,
          expectedMoveIn,
          expectedMoveOut,
        );

        const reviewedAt = new Date();
        const updated = await transaction.intakeRequest.updateMany({
          where: {
            id: intakeRequestId,
            organizationId: context.organizationId,
            propertyId,
            status: IntakeRequestStatus.PENDING,
          },
          data: {
            status: IntakeRequestStatus.APPROVED,
            reviewedBy: actorUserId,
            reviewedAt,
            rejectionReason: null,
            tenantId: tenant.id,
            expectedMoveOutDate: expectedMoveOut,
            governmentIdDocumentUrl: rawData["Government ID"],
          },
        });
        if (updated.count !== 1) throw this.reviewConflict();

        await transaction.auditEvent.create({
          data: {
            organizationId: context.organizationId,
            propertyId,
            actorUserId,
            action: "intake.approved",
            entityType: "IntakeRequest",
            entityId: intakeRequestId,
            metadata: {
              tenantId: tenant.id,
              allocationId: allocation.id,
              bedId,
            },
          },
        });
        return { tenant, allocation, status: IntakeRequestStatus.APPROVED };
      },
      { isolationLevel: Prisma.TransactionIsolationLevel.Serializable },
    );
  }

  async reject(
    propertyId: string,
    intakeRequestId: string,
    reason: string,
    actorUserId: string,
  ) {
    const context = await this.requirePermission(
      actorUserId,
      "intake.review",
      propertyId,
    );
    const request = await this.prisma.$transaction(async (transaction) => {
      const updated = await transaction.intakeRequest.updateMany({
        where: {
          id: intakeRequestId,
          organizationId: context.organizationId,
          propertyId,
          status: IntakeRequestStatus.PENDING,
        },
        data: {
          status: IntakeRequestStatus.REJECTED,
          rejectionReason: reason,
          reviewedBy: actorUserId,
          reviewedAt: new Date(),
        },
      });
      if (updated.count !== 1) throw this.notFound();

      await transaction.auditEvent.create({
        data: {
          organizationId: context.organizationId,
          propertyId,
          actorUserId,
          action: "intake.rejected",
          entityType: "IntakeRequest",
          entityId: intakeRequestId,
          reason,
        },
      });
      return transaction.intakeRequest.findFirstOrThrow({
        where: {
          id: intakeRequestId,
          organizationId: context.organizationId,
          propertyId,
        },
      });
    });
    const rawData = intakeRawData(request.rawData);
    const notificationQueued = await this.queueReviewNotification(
      "intake.rejected",
      intakeRequestId,
      rawData.Email,
      reason,
    );
    return { ...request, notificationQueued };
  }

  private async queueReviewNotification(
    name: "intake.approved" | "intake.rejected",
    requestId: string,
    to: string,
    reason?: string,
  ): Promise<boolean> {
    if (!this.email.isConfigured()) return false;
    if (!to) {
      this.logger.error(
        `Could not queue ${name} notification for intake request ${requestId}: recipient email is missing`,
      );
      return false;
    }

    try {
      await this.notificationQueue.add(
        name,
        { to, ...(reason ? { reason } : {}) },
        {
          jobId: `${name.replace(".", "-")}-${requestId}`,
          attempts: 3,
          backoff: { type: "exponential", delay: 30_000 },
          removeOnComplete: 100,
          removeOnFail: 100,
        },
      );
      return true;
    } catch (error) {
      this.logger.error(
        `Could not queue ${name} notification for intake request ${requestId}`,
        error instanceof Error ? error.stack : undefined,
      );
      return false;
    }
  }

  private async queueNewIntakeNotifications(
    to: string | null | undefined,
    requestIds: readonly string[],
  ): Promise<void> {
    if (!to || requestIds.length === 0 || !this.email.isConfigured()) return;
    for (const requestId of requestIds) {
      try {
        await this.notificationQueue.add(
          "intake.created",
          { to },
          {
            jobId: `intake-created-${requestId}`,
            attempts: 3,
            backoff: { type: "exponential", delay: 30_000 },
            removeOnComplete: 100,
            removeOnFail: 100,
          },
        );
      } catch (error) {
        this.logger.error(
          `Could not queue intake.created notification for request ${requestId}`,
          error instanceof Error ? error.stack : undefined,
        );
      }
    }
  }

  private async requirePermission(
    actorUserId: string,
    permission: "intake.read" | "intake.review" | "lead.manage",
    propertyId: string,
  ): Promise<TenantContextValue> {
    const context = this.tenantContext.current();
    if (!context || context.userId !== actorUserId) {
      throw new AppException(
        HttpStatus.FORBIDDEN,
        AppErrorCode.FORBIDDEN,
        "An organization session is required",
      );
    }

    if (
      context.roleKey !== "owner_admin" &&
      !context.propertyIds.includes(propertyId)
    ) {
      throw this.notFound();
    }
    if (
      !(await this.policy.can(actorUserId, permission, {
        propertyId,
        tenantContext: context,
      }))
    ) {
      throw this.notFound();
    }
    return context;
  }

  private async ensureNoDuplicateTenant(
    transaction: Prisma.TransactionClient,
    organizationId: string,
    email?: string | null,
    phone?: string | null,
  ) {
    const identityFilters: Prisma.TenantWhereInput[] = [];
    if (email?.trim()) {
      identityFilters.push({
        email: { equals: email.trim().toLowerCase(), mode: "insensitive" },
      });
    }
    if (phone?.trim()) identityFilters.push({ phone: phone.trim() });
    if (identityFilters.length === 0) return;

    const existing = await transaction.tenant.findFirst({
      where: { organizationId, OR: identityFilters },
      select: { id: true },
    });
    if (existing) {
      throw new AppException(
        HttpStatus.CONFLICT,
        AppErrorCode.DUPLICATE_RESOURCE,
        "A tenant with this email or phone already exists in this organization",
      );
    }
  }

  private throwConcurrentConversionConflict(error: unknown): never {
    if (
      error instanceof Prisma.PrismaClientKnownRequestError &&
      error.code === "P2034"
    ) {
      throw this.reviewConflict();
    }
    throw error;
  }

  private reviewConflict(): AppException {
    return new AppException(
      HttpStatus.CONFLICT,
      AppErrorCode.ALLOCATION_CONFLICT,
      "The enquiry or intake request changed while being reviewed",
    );
  }

  private notFound(): AppException {
    return new AppException(
      HttpStatus.NOT_FOUND,
      AppErrorCode.NOT_FOUND,
      "Resource not found",
    );
  }
}

function trendMetric(current: number, previous: number) {
  const percentage =
    previous === 0
      ? current === 0
        ? 0
        : null
      : Math.round(((current - previous) / previous) * 100);
  return { current, previous, percentage };
}

function mapSheetRows(values: unknown[][], locale = "en_US"): IntakeRow[] {
  if (values.length === 0) {
    throw new Error("bad headers: the worksheet is empty");
  }
  const headers = values[0].map((value) =>
    asCell(value).replace(/\s+/g, " ").toLowerCase(),
  );
  const indexes = new Map(
    headers.map((header, index) => [header, index] as const),
  );
  const columnIndexes = new Map<string, number>();
  for (const column of SHEET_COLUMNS) {
    const aliases = HEADER_ALIASES[column];
    let index = aliases
      .map((alias) => indexes.get(alias.toLowerCase()))
      .find((value) => value !== undefined);
    if (column === "Government ID" && index === undefined) {
      index = headers.findIndex((header) => header.startsWith("government id"));
      if (index < 0) index = undefined;
    }
    if (index !== undefined) columnIndexes.set(column, index);
  }
  const missingColumns = REQUIRED_COLUMNS.filter(
    (column) => !columnIndexes.has(column),
  );
  if (missingColumns.length > 0) {
    const details = missingColumns
      .map((column) => {
        const accepted = HEADER_ALIASES[column].join(" / ");
        const prefix =
          column === "Government ID"
            ? " / headings starting with Government ID"
            : "";
        return `"${column}" (accepted headings: ${accepted}${prefix})`;
      })
      .join(", ");
    throw new Error(
      `Google Sheet validation failed: missing required heading(s) ${details}`,
    );
  }
  const uniqueRows = new Map<string, IntakeRow>();

  for (const valuesRow of values.slice(1)) {
    if (valuesRow.every((value) => asCell(value) === "")) continue;
    const rawData = Object.fromEntries(
      SHEET_COLUMNS.map((column) => {
        const index = columnIndexes.get(column);
        const cell =
          index === undefined ? "" : asCell(valuesRow[index], column);
        const parsedDate = DATE_COLUMNS.some(
          (dateColumn) => dateColumn === column,
        )
          ? parseSheetDate(cell, locale)
          : null;
        const normalizedCell =
          parsedDate && /^\d{1,2}[/-]\d{1,2}[/-]\d{4}/.test(cell)
            ? parsedDate.toISOString()
            : cell;
        return [column, normalizedCell];
      }),
    ) as IntakeRow["rawData"];
    const rowKey = intakeRowKeyFor(rawData.Timestamp, rawData.Email, rawData);
    const validationErrors = [
      ...missingColumns.map((column) => `Missing column "${column}"`),
    ];
    for (const column of REQUIRED_COLUMNS) {
      if (!rawData[column].trim()) {
        validationErrors.push(`${column} is required`);
      }
    }
    if (rawData.Email && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(rawData.Email)) {
      validationErrors.push("Email is invalid");
    }
    if (rawData.Phone) {
      const digits = rawData.Phone.replace(/\D/g, "");
      if (!/^[+]?[\d ()-]+$/.test(rawData.Phone) || digits.length !== 10) {
        validationErrors.push("Phone is invalid");
      }
    }
    for (const column of [
      "Timestamp",
      "Expected move-in date",
      "Expected move-out date",
    ] as const) {
      if (rawData[column] && !parseSheetDate(rawData[column], locale)) {
        validationErrors.push(`${column} is invalid`);
      }
    }
    if (
      rawData["Government ID"] &&
      !isGoogleDriveDocumentUrl(rawData["Government ID"])
    ) {
      validationErrors.push("Government ID is invalid");
    }
    const moveInDate = parseSheetDate(rawData["Expected move-in date"], locale);
    const moveOutDate = parseSheetDate(
      rawData["Expected move-out date"],
      locale,
    );
    if (
      moveInDate &&
      moveOutDate &&
      moveOutDate.getTime() <= moveInDate.getTime()
    ) {
      validationErrors.push(
        "Expected move-out date must be after Expected move-in date",
      );
    }
    uniqueRows.set(rowKey, { sheetRowKey: rowKey, rawData, validationErrors });
  }
  return [...uniqueRows.values()];
}

function asCell(
  value: unknown,
  column?: (typeof SHEET_COLUMNS)[number],
): string {
  if (value === null || value === undefined) return "";
  if (
    typeof value === "number" &&
    Number.isFinite(value) &&
    (column === "Timestamp" ||
      column === "Expected move-in date" ||
      column === "Expected move-out date")
  ) {
    const milliseconds =
      Date.UTC(1899, 11, 30) + Math.round(value * 24 * 60 * 60 * 1000);
    const date = new Date(milliseconds);
    if (!Number.isNaN(date.getTime())) return date.toISOString();
  }
  return String(value).trim();
}

function intakeRawData(value: Prisma.JsonValue): IntakeRow["rawData"] {
  if (!value || Array.isArray(value) || typeof value !== "object") {
    throw new AppException(
      HttpStatus.BAD_REQUEST,
      AppErrorCode.VALIDATION_FAILED,
      "The intake data is malformed",
    );
  }
  const rawData = value as Prisma.JsonObject;
  return Object.fromEntries(
    SHEET_COLUMNS.map((column) => [column, asCell(rawData[column])]),
  ) as IntakeRow["rawData"];
}

function omitGovernmentIdDocument(value: Prisma.JsonValue): Prisma.JsonObject {
  const rawData = intakeRawData(value);
  const safeRawData: Partial<IntakeRow["rawData"]> = { ...rawData };
  delete safeRawData["Government ID"];
  return safeRawData as Prisma.JsonObject;
}

const DATE_COLUMNS = [
  "Timestamp",
  "Expected move-in date",
  "Expected move-out date",
] as const;

function isGoogleDriveDocumentUrl(value: string): boolean {
  try {
    const url = new URL(value);
    return (
      url.protocol === "https:" &&
      (url.hostname === "drive.google.com" ||
        url.hostname === "docs.google.com")
    );
  } catch {
    return false;
  }
}

export function parseSheetDate(value: string, locale = "en_US"): Date | null {
  const trimmed = value.trim();
  const serial = /^\d+(?:\.\d+)?$/.exec(trimmed);
  if (serial) {
    const serialDate = googleSerialDate(Number(serial[0]));
    if (serialDate) return serialDate;
  }
  const isoDate = /^(\d{4})-(\d{1,2})-(\d{1,2})$/.exec(trimmed);
  if (isoDate) {
    return validUtcDate(
      Number(isoDate[1]),
      Number(isoDate[2]),
      Number(isoDate[3]),
    );
  }

  const isoDateTime = /^(\d{4})-(\d{1,2})-(\d{1,2})(?:T|$)/.exec(trimmed);
  if (
    isoDateTime &&
    !validUtcDate(
      Number(isoDateTime[1]),
      Number(isoDateTime[2]),
      Number(isoDateTime[3]),
    )
  ) {
    return null;
  }

  const localizedDate =
    /^(\d{1,2})[/-](\d{1,2})[/-](\d{4})(?:\s+(\d{1,2}):(\d{2})(?::(\d{2}))?\s*(AM|PM)?)?$/i.exec(
      trimmed,
    );
  if (localizedDate) {
    const first = Number(localizedDate[1]);
    const second = Number(localizedDate[2]);
    const year = Number(localizedDate[3]);
    const usLocale = /^(en[_-]us|en[_-]ph)/i.test(locale);
    const dayFirst = first > 12 || (second <= 12 && !usLocale);
    const month = dayFirst ? second : first;
    const day = dayFirst ? first : second;
    let hour = Number(localizedDate[4] ?? 0);
    const minute = Number(localizedDate[5] ?? 0);
    const secondValue = Number(localizedDate[6] ?? 0);
    const meridiem = localizedDate[7]?.toUpperCase();
    if (meridiem === "PM" && hour < 12) hour += 12;
    if (meridiem === "AM" && hour === 12) hour = 0;
    return validUtcDate(year, month, day, hour, minute, secondValue);
  }

  const parsed = new Date(trimmed);
  return Number.isNaN(parsed.getTime()) ? null : parsed;
}

function googleSerialDate(value: number): Date | null {
  if (!Number.isFinite(value) || value < 1 || value > 2958465) return null;
  const milliseconds =
    Date.UTC(1899, 11, 30) + Math.round(value * 24 * 60 * 60 * 1000);
  const date = new Date(milliseconds);
  return Number.isNaN(date.getTime()) ? null : date;
}

function validUtcDate(
  year: number,
  month: number,
  day: number,
  hour = 0,
  minute = 0,
  second = 0,
): Date | null {
  const parsed = new Date(Date.UTC(year, month - 1, day, hour, minute, second));
  if (
    parsed.getUTCFullYear() !== year ||
    parsed.getUTCMonth() !== month - 1 ||
    parsed.getUTCDate() !== day ||
    hour > 23 ||
    minute > 59 ||
    second > 59
  ) {
    return null;
  }
  return parsed;
}

export const intakeRowKeyFor = (
  timestamp: string,
  email: string,
  incompleteRowData?: IntakeRow["rawData"],
): string => {
  const identity = `${timestamp.trim()}\0${email.trim().toLowerCase()}`;
  const missingIdentity = !timestamp.trim() || !email.trim();
  const keyInput =
    missingIdentity && incompleteRowData
      ? `${identity}\0${JSON.stringify(
          SHEET_COLUMNS.map((column) => incompleteRowData[column]),
        )}`
      : identity;
  return createHash("sha256").update(keyInput).digest("hex");
};

export const validateSheetRows = mapSheetRows;

function safeSheetSyncError(error: unknown): string {
  const message = error instanceof Error ? error.message : "";
  if (
    message.startsWith("bad headers:") ||
    message.startsWith("Google Sheet validation failed:") ||
    message.startsWith("worksheet not found:") ||
    message === "invalid Google Sheet URL"
  ) {
    return message;
  }
  return googleSheetsFailureReason(error);
}

function sameImportedRow(
  existing: { rawData: Prisma.JsonValue; validationErrors: string[] },
  incoming: IntakeRow,
): boolean {
  const rawData = intakeRawData(existing.rawData);
  return (
    SHEET_COLUMNS.every(
      (column) => rawData[column] === incoming.rawData[column],
    ) &&
    existing.validationErrors.length === incoming.validationErrors.length &&
    existing.validationErrors.every(
      (error, index) => error === incoming.validationErrors[index],
    )
  );
}
