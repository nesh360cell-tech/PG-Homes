import { HttpStatus, Injectable } from '@nestjs/common';
import {
  BookingStatus,
  ComplaintPriority,
  ComplaintStatus,
  ExpenseStatus,
  LeadStatus,
  Prisma,
  VisitorStatus,
} from "../prisma/generated-prisma";
import { PolicyService } from '../authorization/policy.service';
import { AppErrorCode } from '../common/app-error-codes';
import { AppException } from '../common/app-exception';
import { Page, paginate } from '../common/pagination';
import { PrismaService } from '../prisma/prisma.service';
import {
  TenantContextService,
  TenantContextValue,
} from '../tenant/tenant-context.service';
import {
  CreateBookingDto,
  CreateComplaintDto,
  CreateComplaintMessageDto,
  ComplaintListQueryDto,
  CreateExpenseDto,
  CreateLeadDto,
  CreateNoticeDto,
  CreateVisitorDto,
  ExpenseTransitionDto,
  LeadListQueryDto,
  OperationsPageQueryDto,
  PublicEnquiryDto,
  UpdateBookingDto,
  UpdateComplaintDto,
  UpdateComplaintSlaDto,
  UpdateLeadDto,
  UpdateNoticeDto,
} from './dto/operations.dto';

const complaintListInclude = {
  messages: {
    take: 1,
    include: { creator: { select: { id: true, name: true } } },
    orderBy: { createdAt: 'asc' as const },
  },
  property: { select: { id: true, name: true } },
  tenant: {
    select: {
      id: true,
      firstName: true,
      lastName: true,
      phone: true,
      property: { select: { id: true, name: true } },
      allocations: {
        where: { status: 'ACTIVE' },
        orderBy: { startedAt: 'desc' },
        take: 1,
        select: {
          bed: {
            select: {
              name: true,
              room: { select: { name: true } },
            },
          },
        },
      },
    },
  },
  assignee: { select: { id: true, name: true } },
} satisfies Prisma.ComplaintInclude;

const complaintDetailInclude = {
  ...complaintListInclude,
  messages: {
    include: { creator: { select: { id: true, name: true } } },
    orderBy: { createdAt: 'asc' as const },
  },
} satisfies Prisma.ComplaintInclude;

@Injectable()
export class OperationsService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly tenantContext: TenantContextService,
    private readonly policy: PolicyService,
  ) {}

  async listPublicProperties(query: OperationsPageQueryDto) {
    if (
      !(await this.policy.can(null, 'property.listing.read', {
        recordState: { published: true },
      }))
    ) {
      throw this.forbidden();
    }
    const where = { isActive: true, isPublished: true };
    return paginate(
      query.page,
      query.limit,
      (skip, take) =>
        this.prisma.property.findMany({
          where,
          select: { id: true, name: true, address: true },
          orderBy: { name: 'asc' },
          skip,
          take,
        }),
      () => this.prisma.property.count({ where }),
    );
  }

  async createPublicEnquiry(input: PublicEnquiryDto) {
    if (!input.email && !input.phone) {
      throw this.invalidInput('An email address or phone number is required');
    }
    if (
      !(await this.policy.can(null, 'lead.create', {
        recordState: { publicEnquiry: true },
      }))
    ) {
      throw this.forbidden();
    }
    const property = await this.prisma.property.findFirst({
      where: {
        id: input.propertyId,
        isActive: true,
        isPublished: true,
      },
      select: { id: true, organizationId: true },
    });
    if (!property) throw this.notFound();

    const lead = await this.prisma.lead.create({
      data: {
        organizationId: property.organizationId,
        propertyId: property.id,
        name: input.name,
        email: input.email,
        phone: input.phone,
        notes: input.message,
        source: 'Website',
      },
      select: { id: true, status: true, createdAt: true },
    });
    return { received: true, lead };
  }

  async listComplaints(
    propertyId: string,
    query: ComplaintListQueryDto,
    actorUserId: string,
  ) {
    const context = this.requireTenant();
    let tenantId: string | undefined;
    if (context.roleKey === 'resident') {
      const tenant = await this.residentTenant(actorUserId, propertyId, context);
      await this.assertPropertyPermission(
        actorUserId,
        'complaint.create',
        propertyId,
        { ownerUserId: actorUserId },
      );
      tenantId = tenant.id;
    } else {
      await this.assertPropertyPermission(
        actorUserId,
        'complaint.manage',
        propertyId,
      );
    }
    const where: Prisma.ComplaintWhereInput = {
      organizationId: context.organizationId,
      propertyId,
      ...(tenantId ? { tenantId } : {}),
      ...(context.roleKey === 'ops' ? { assigneeUserId: actorUserId } : {}),
      ...(query.category ? { category: query.category } : {}),
      ...(query.priority ? { priority: query.priority } : {}),
      ...(query.status
        ? query.status === ComplaintStatus.RESOLVED
          ? {
              status: {
                in: [ComplaintStatus.RESOLVED, ComplaintStatus.CLOSED],
              },
            }
          : { status: query.status }
        : {}),
      ...(query.search
        ? { OR: this.complaintSearch(query.search) }
        : {}),
    };
    if (query.overdue) {
      const slaHours = await this.complaintSlaHours(context.organizationId);
      where.status = {
        in: [ComplaintStatus.OPEN, ComplaintStatus.IN_PROGRESS],
      };
      where.createdAt = {
        lt: new Date(Date.now() - slaHours * 60 * 60 * 1000),
      };
    }
    return paginate(
      query.page,
      query.limit,
      (skip, take) =>
        this.prisma.complaint.findMany({
          where,
          include: complaintListInclude,
          orderBy: [{ createdAt: 'desc' }, { ticketNumber: 'desc' }],
          skip,
          take,
        }),
      () => this.prisma.complaint.count({ where }),
    );
  }

  async complaintWorkspaceSummary(propertyId: string, actorUserId: string) {
    const context = await this.assertPropertyPermission(
      actorUserId,
      'complaint.manage',
      propertyId,
    );
    const accessScope: Prisma.ComplaintWhereInput = {
      organizationId: context.organizationId,
      propertyId,
      ...(context.roleKey === 'ops' ? { assigneeUserId: actorUserId } : {}),
    };
    const slaHours = await this.complaintSlaHours(context.organizationId);
    const now = new Date();
    const activeOverdueWhere: Prisma.ComplaintWhereInput = {
      ...accessScope,
      status: { in: [ComplaintStatus.OPEN, ComplaintStatus.IN_PROGRESS] },
      createdAt: { lt: new Date(now.getTime() - slaHours * 60 * 60 * 1000) },
    };
    const sixMonthStart = new Date(
      Date.UTC(now.getUTCFullYear(), now.getUTCMonth() - 5, 1),
    );
    const [
      total,
      open,
      inProgress,
      resolved,
      overdue,
      categoryGroups,
      createdRecords,
      resolvedRecords,
    ] = await Promise.all([
      this.prisma.complaint.count({ where: accessScope }),
      this.prisma.complaint.count({
        where: { ...accessScope, status: ComplaintStatus.OPEN },
      }),
      this.prisma.complaint.count({
        where: { ...accessScope, status: ComplaintStatus.IN_PROGRESS },
      }),
      this.prisma.complaint.count({
        where: {
          ...accessScope,
          status: { in: [ComplaintStatus.RESOLVED, ComplaintStatus.CLOSED] },
        },
      }),
      this.prisma.complaint.count({ where: activeOverdueWhere }),
      this.prisma.complaint.groupBy({
        by: ['category'],
        where: accessScope,
        _count: { _all: true },
      }),
      this.prisma.complaint.findMany({
        where: { ...accessScope, createdAt: { gte: sixMonthStart } },
        select: { createdAt: true },
      }),
      this.prisma.complaint.findMany({
        where: {
          ...accessScope,
          status: { in: [ComplaintStatus.RESOLVED, ComplaintStatus.CLOSED] },
        },
        select: { createdAt: true, resolvedAt: true, updatedAt: true },
      }),
    ]);

    const countsByMonth = new Map<string, number>();
    for (const complaint of createdRecords) {
      const key = `${complaint.createdAt.getUTCFullYear()}-${String(
        complaint.createdAt.getUTCMonth() + 1,
      ).padStart(2, '0')}`;
      countsByMonth.set(key, (countsByMonth.get(key) ?? 0) + 1);
    }
    const trend = Array.from({ length: 6 }, (_, index) => {
      const date = new Date(
        Date.UTC(now.getUTCFullYear(), now.getUTCMonth() - 5 + index, 1),
      );
      const key = `${date.getUTCFullYear()}-${String(
        date.getUTCMonth() + 1,
      ).padStart(2, '0')}`;
      return {
        month: date.toLocaleString('en', { month: 'short', timeZone: 'UTC' }),
        count: countsByMonth.get(key) ?? 0,
      };
    });

    let resolutionHoursTotal = 0;
    let onTimeCount = 0;
    let resolvedSlaBreaches = 0;
    for (const complaint of resolvedRecords) {
      const resolvedAt = complaint.resolvedAt ?? complaint.updatedAt;
      const hours = Math.max(
        0,
        (resolvedAt.getTime() - complaint.createdAt.getTime()) / 3_600_000,
      );
      resolutionHoursTotal += hours;
      if (hours <= slaHours) onTimeCount++;
      else resolvedSlaBreaches++;
    }
    const resolvedCount = resolvedRecords.length;
    return {
      total,
      open,
      inProgress,
      resolved,
      overdue,
      slaHours,
      categories: categoryGroups
        .map(({ category, _count }) => ({
          category: category ?? 'Other',
          count: _count._all,
        }))
        .sort((first, second) => second.count - first.count),
      trend,
      resolution: {
        resolvedCount,
        onTimeCount,
        onTimePercent:
          resolvedCount === 0
            ? null
            : Math.round((onTimeCount / resolvedCount) * 100),
        resolutionHoursTotal,
        averageResolutionHours:
          resolvedCount === 0 ? null : resolutionHoursTotal / resolvedCount,
        breaches: overdue + resolvedSlaBreaches,
      },
    };
  }

  async listComplaintAssignees(propertyId: string, actorUserId: string) {
    const context = await this.assertPropertyPermission(
      actorUserId,
      'complaint.manage',
      propertyId,
    );
    const memberships = await this.prisma.userMembership.findMany({
      where: {
        organizationId: context.organizationId,
        isActive: true,
        assignments: {
          some: { organizationId: context.organizationId, propertyId },
        },
      },
      select: {
        user: { select: { id: true, name: true } },
        role: {
          select: {
            permissions: {
              select: { permission: { select: { key: true } } },
            },
          },
        },
      },
      orderBy: { user: { name: 'asc' } },
    });
    const data = memberships
      .filter((membership) =>
        membership.role.permissions.some(
          ({ permission }) => permission.key === 'complaint.manage',
        ),
      )
      .map(({ user }) => user);
    return { data };
  }

  async getComplaint(
    propertyId: string,
    complaintId: string,
    actorUserId: string,
  ) {
    const context = this.requireTenant();
    const complaint = await this.prisma.complaint.findFirst({
      where: {
        id: complaintId,
        organizationId: context.organizationId,
        propertyId,
        ...(context.roleKey === 'ops' ? { assigneeUserId: actorUserId } : {}),
      },
      include: complaintDetailInclude,
    });
    if (
      !complaint ||
      (context.roleKey === 'ops' && complaint.assigneeUserId !== actorUserId)
    ) {
      throw this.notFound();
    }
    if (context.roleKey === 'resident') {
      const tenant = await this.residentTenant(actorUserId, propertyId, context);
      if (complaint.tenantId !== tenant.id) throw this.notFound();
      await this.assertPropertyPermission(
        actorUserId,
        'complaint.create',
        propertyId,
        { ownerUserId: actorUserId },
        true,
      );
    } else {
      await this.assertPropertyPermission(
        actorUserId,
        'complaint.manage',
        propertyId,
        undefined,
        true,
      );
    }
    return complaint;
  }

  async createComplaint(
    propertyId: string,
    input: CreateComplaintDto,
    actorUserId: string,
  ) {
    const context = this.requireTenant();
    await this.requireProperty(propertyId, context);
    const allowed =
      (await this.policy.can(actorUserId, 'complaint.manage', {
        propertyId,
        tenantContext: context,
      })) ||
      (await this.policy.can(actorUserId, 'complaint.create', {
        propertyId,
        tenantContext: context,
        recordState: { ownerUserId: actorUserId },
      }));
    if (!allowed) throw this.forbidden();
    const tenant =
      context.roleKey === 'resident'
        ? await this.residentTenant(actorUserId, propertyId, context)
        : null;
    return this.prisma.$transaction(async (transaction) => {
      const organization = await transaction.organization.update({
        where: { id: context.organizationId },
        data: { nextComplaintTicketNumber: { increment: 1 } },
        select: { nextComplaintTicketNumber: true },
      });
      const complaint = await transaction.complaint.create({
        data: {
          organizationId: context.organizationId,
          propertyId,
          tenantId: tenant?.id,
          ticketNumber: organization.nextComplaintTicketNumber - 1,
          assigneeUserId: context.roleKey === 'ops' ? actorUserId : null,
          subject: input.subject,
          description: input.description,
          category: input.category,
          priority: input.priority ?? ComplaintPriority.MEDIUM,
        },
      });
      await transaction.complaintMessage.create({
        data: {
          organizationId: context.organizationId,
          complaintId: complaint.id,
          createdByUserId: actorUserId,
          body: input.description,
        },
      });
      await transaction.auditEvent.create({
        data: {
          organizationId: context.organizationId,
          propertyId,
          actorUserId,
          action: 'complaint.created',
          entityType: 'Complaint',
          entityId: complaint.id,
          metadata: {
            ticketNumber: complaint.ticketNumber,
            category: complaint.category,
            priority: complaint.priority,
          },
        },
      });
      return transaction.complaint.findFirstOrThrow({
        where: {
          id: complaint.id,
          organizationId: context.organizationId,
          propertyId,
        },
        include: complaintDetailInclude,
      });
    });
  }

  async updateComplaint(
    propertyId: string,
    complaintId: string,
    input: UpdateComplaintDto,
    actorUserId: string,
  ) {
    const context = await this.assertPropertyPermission(
      actorUserId,
      'complaint.manage',
      propertyId,
      undefined,
      true,
    );
    if (
      input.status === undefined &&
      input.priority === undefined &&
      input.assigneeUserId === undefined
    ) {
      throw this.invalidInput('At least one complaint field must be updated');
    }
    return this.prisma.$transaction(async (transaction) => {
      const where: Prisma.ComplaintWhereInput = {
        id: complaintId,
        organizationId: context.organizationId,
        propertyId,
        ...(context.roleKey === 'ops'
          ? { assigneeUserId: actorUserId }
          : {}),
      };
      const current = await transaction.complaint.findFirst({
        where,
        select: {
          id: true,
          status: true,
          priority: true,
          assigneeUserId: true,
        },
      });
      if (!current) throw this.notFound();
      if (input.assigneeUserId !== undefined) {
        if (context.roleKey === 'ops') throw this.notFound();
        if (input.assigneeUserId !== null) {
          await this.assertComplaintAssignee(
            context.organizationId,
            propertyId,
            input.assigneeUserId,
          );
        }
      }
      const data: Prisma.ComplaintUncheckedUpdateManyInput = {};
      if (input.status !== undefined) {
        data.status = input.status;
        data.resolvedAt =
          input.status === ComplaintStatus.RESOLVED ||
          input.status === ComplaintStatus.CLOSED
            ? current.status === ComplaintStatus.RESOLVED ||
              current.status === ComplaintStatus.CLOSED
              ? undefined
              : new Date()
            : null;
      }
      if (input.priority !== undefined) data.priority = input.priority;
      if (input.assigneeUserId !== undefined) {
        data.assigneeUserId = input.assigneeUserId;
      }
      const updated = await transaction.complaint.updateMany({
        where,
        data,
      });
      if (updated.count !== 1) throw this.notFound();
      await transaction.auditEvent.create({
        data: {
          organizationId: context.organizationId,
          propertyId,
          actorUserId,
          action: 'complaint.updated',
          entityType: 'Complaint',
          entityId: complaintId,
          metadata: {
            ...(input.status !== undefined
              ? { status: { old: current.status, new: input.status } }
              : {}),
            ...(input.priority !== undefined
              ? { priority: { old: current.priority, new: input.priority } }
              : {}),
            ...(input.assigneeUserId !== undefined
              ? {
                  assigneeUserId: {
                    old: current.assigneeUserId,
                    new: input.assigneeUserId,
                  },
                }
              : {}),
          },
        },
      });
      return transaction.complaint.findFirstOrThrow({
        where: {
          id: complaintId,
          organizationId: context.organizationId,
          propertyId,
        },
        include: complaintDetailInclude,
      });
    });
  }

  async replyToComplaint(
    propertyId: string,
    complaintId: string,
    input: CreateComplaintMessageDto,
    actorUserId: string,
  ) {
    const complaint = await this.getComplaint(
      propertyId,
      complaintId,
      actorUserId,
    );
    const context = this.requireTenant();
    await this.prisma.complaintMessage.create({
      data: {
        organizationId: context.organizationId,
        complaintId: complaint.id,
        createdByUserId: actorUserId,
        body: input.body,
      },
    });
    return this.getComplaint(propertyId, complaintId, actorUserId);
  }

  async updateComplaintSla(
    propertyId: string,
    input: UpdateComplaintSlaDto,
    actorUserId: string,
  ) {
    const context = await this.assertPropertyPermission(
      actorUserId,
      'complaint.manage',
      propertyId,
    );
    if (
      !(await this.policy.can(actorUserId, 'organization.update', {
        tenantContext: context,
      }))
    ) {
      throw this.forbidden();
    }
    return this.prisma.$transaction(async (transaction) => {
      const organization = await transaction.organization.findFirst({
        where: { id: context.organizationId },
        select: { complaintSlaHours: true },
      });
      if (!organization) throw this.notFound();
      const updated = await transaction.organization.update({
        where: { id: context.organizationId },
        data: { complaintSlaHours: input.complaintSlaHours },
        select: { complaintSlaHours: true },
      });
      await transaction.auditEvent.create({
        data: {
          organizationId: context.organizationId,
          propertyId,
          actorUserId,
          action: 'complaint.sla_updated',
          entityType: 'Organization',
          entityId: context.organizationId,
          metadata: {
            oldValue: organization.complaintSlaHours,
            newValue: updated.complaintSlaHours,
          },
        },
      });
      return updated;
    });
  }

  private complaintSearch(search: string): Prisma.ComplaintWhereInput[] {
    const value = search.trim();
    const ticketNumberValue = value.toUpperCase().startsWith('TKT-')
      ? value.slice(4)
      : value;
    const ticketNumber = /^\d+$/.test(ticketNumberValue)
      ? Number(ticketNumberValue)
      : undefined;
    return [
      { subject: { contains: value, mode: 'insensitive' } },
      { id: { contains: value, mode: 'insensitive' } },
      {
        tenant: {
          is: {
            OR: [
              { firstName: { contains: value, mode: 'insensitive' } },
              { lastName: { contains: value, mode: 'insensitive' } },
            ],
          },
        },
      },
      ...(ticketNumber !== undefined && Number.isSafeInteger(ticketNumber)
        ? [{ ticketNumber }]
        : []),
    ];
  }

  private async complaintSlaHours(organizationId: string): Promise<number> {
    const organization = await this.prisma.organization.findFirst({
      where: { id: organizationId },
      select: { complaintSlaHours: true },
    });
    if (!organization) throw this.notFound();
    return organization.complaintSlaHours;
  }

  private async assertComplaintAssignee(
    organizationId: string,
    propertyId: string,
    userId: string,
  ): Promise<void> {
    const membership = await this.prisma.userMembership.findFirst({
      where: {
        organizationId,
        userId,
        isActive: true,
        assignments: {
          some: { organizationId, propertyId },
        },
      },
      select: {
        role: {
          select: {
            permissions: {
              select: { permission: { select: { key: true } } },
            },
          },
        },
      },
    });
    if (
      !membership?.role.permissions.some(
        ({ permission }) => permission.key === 'complaint.manage',
      )
    ) {
      throw this.notFound();
    }
  }

  async listVisitors(
    propertyId: string,
    query: OperationsPageQueryDto,
    actorUserId: string,
  ) {
    const context = await this.assertPropertyPermission(
      actorUserId,
      'visitor.manage',
      propertyId,
    );
    const where = { organizationId: context.organizationId, propertyId };
    return paginate(
      query.page,
      query.limit,
      (skip, take) =>
        this.prisma.visitor.findMany({
          where,
          orderBy: { expectedAt: 'desc' },
          skip,
          take,
        }),
      () => this.prisma.visitor.count({ where }),
    );
  }

  async createVisitor(
    propertyId: string,
    input: CreateVisitorDto,
    actorUserId: string,
  ) {
    const context = await this.assertPropertyPermission(
      actorUserId,
      'visitor.manage',
      propertyId,
    );
    if (input.tenantId) {
      const tenant = await this.prisma.tenant.findFirst({
        where: {
          id: input.tenantId,
          organizationId: context.organizationId,
          propertyId,
          isActive: true,
        },
        select: { id: true },
      });
      if (!tenant) throw this.notFound();
    }
    return this.prisma.visitor.create({
      data: {
        organizationId: context.organizationId,
        propertyId,
        tenantId: input.tenantId,
        name: input.name,
        phone: input.phone,
        purpose: input.purpose,
        expectedAt: input.expectedAt ? new Date(input.expectedAt) : undefined,
      },
    });
  }

  async updateVisitorStatus(
    propertyId: string,
    visitorId: string,
    status: VisitorStatus,
    reason: string,
    actorUserId: string,
  ) {
    const context = await this.assertPropertyPermission(
      actorUserId,
      'visitor.manage',
      propertyId,
      undefined,
      true,
    );
    const visitor = await this.prisma.visitor.findFirst({
      where: {
        id: visitorId,
        organizationId: context.organizationId,
        propertyId,
      },
    });
    if (!visitor) throw this.notFound();
    const transitions: Record<VisitorStatus, readonly VisitorStatus[]> = {
      EXPECTED: [VisitorStatus.CHECKED_IN, VisitorStatus.CANCELLED],
      CHECKED_IN: [VisitorStatus.CHECKED_OUT],
      CHECKED_OUT: [],
      CANCELLED: [],
    };
    if (!transitions[visitor.status].includes(status)) {
      throw this.conflict('Visitor status transition is not allowed');
    }
    return this.prisma.$transaction(async (transaction) => {
      const updated = await transaction.visitor.updateMany({
        where: {
          id: visitor.id,
          organizationId: context.organizationId,
          propertyId,
          status: visitor.status,
        },
        data: {
          status,
          ...(status === VisitorStatus.CHECKED_IN
            ? { checkedInAt: new Date() }
            : {}),
          ...(status === VisitorStatus.CHECKED_OUT
            ? { checkedOutAt: new Date() }
            : {}),
        },
      });
      if (updated.count !== 1) {
        throw this.conflict('Visitor status changed; reload and retry');
      }
      await transaction.auditEvent.create({
        data: {
          organizationId: context.organizationId,
          propertyId,
          actorUserId,
          action: `visitor.${status.toLowerCase()}`,
          entityType: 'Visitor',
          entityId: visitor.id,
          reason,
          metadata: {
            fromStatus: visitor.status,
            toStatus: status,
            propertyId,
          },
        },
      });
      return transaction.visitor.findFirstOrThrow({
        where: {
          id: visitor.id,
          organizationId: context.organizationId,
          propertyId,
        },
      });
    });
  }

  async listNotices(
    propertyId: string,
    query: OperationsPageQueryDto,
    actorUserId: string,
  ) {
    const context = this.requireTenant();
    let includeDrafts = false;
    if (context.roleKey === 'resident') {
      await this.residentTenant(actorUserId, propertyId, context);
      await this.assertPropertyPermission(
        actorUserId,
        'notice.read',
        propertyId,
        { ownerUserId: actorUserId },
      );
    } else {
      await this.requireProperty(propertyId, context);
      const canRead =
        (await this.policy.can(actorUserId, 'notice.read', {
          propertyId,
          tenantContext: context,
        })) ||
        (await this.policy.can(actorUserId, 'property.manage', {
          propertyId,
          tenantContext: context,
        }));
      if (!canRead) throw this.forbidden();
      includeDrafts = await this.policy.can(
        actorUserId,
        'property.manage',
        { propertyId, tenantContext: context },
      );
    }
    const where: Prisma.NoticeWhereInput = {
      organizationId: context.organizationId,
      propertyId,
      ...(includeDrafts
        ? {}
        : {
            publishedAt: { lte: new Date() },
            OR: [{ expiresAt: null }, { expiresAt: { gt: new Date() } }],
          }),
    };
    return paginate(
      query.page,
      query.limit,
      (skip, take) =>
        this.prisma.notice.findMany({
          where,
          orderBy: { createdAt: 'desc' },
          skip,
          take,
        }),
      () => this.prisma.notice.count({ where }),
    );
  }

  async createNotice(
    propertyId: string,
    input: CreateNoticeDto,
    actorUserId: string,
  ) {
    const context = await this.assertPropertyPermission(
      actorUserId,
      'property.manage',
      propertyId,
    );
    const expiresAt = input.expiresAt ? new Date(input.expiresAt) : null;
    this.validateExpiry(expiresAt);
    return this.prisma.notice.create({
      data: {
        organizationId: context.organizationId,
        propertyId,
        title: input.title,
        body: input.body,
        publishedAt: input.publishNow ? new Date() : null,
        expiresAt,
      },
    });
  }

  async updateNotice(
    propertyId: string,
    noticeId: string,
    input: UpdateNoticeDto,
    actorUserId: string,
  ) {
    if (
      input.title === undefined &&
      input.body === undefined &&
      input.expiresAt === undefined &&
      input.publishNow === undefined
    ) {
      throw new AppException(
        HttpStatus.BAD_REQUEST,
        AppErrorCode.EMPTY_UPDATE,
        'At least one notice field must be provided',
      );
    }
    const context = await this.assertPropertyPermission(
      actorUserId,
      'property.manage',
      propertyId,
      undefined,
      true,
    );
    const existing = await this.prisma.notice.findFirst({
      where: {
        id: noticeId,
        organizationId: context.organizationId,
        propertyId,
      },
    });
    if (!existing) throw this.notFound();
    const expiresAt =
      input.expiresAt === undefined
        ? existing.expiresAt
        : input.expiresAt
          ? new Date(input.expiresAt)
          : null;
    this.validateExpiry(expiresAt);
    const noticeUpdate: Prisma.NoticeUpdateManyMutationInput = {
      ...(input.title !== undefined ? { title: input.title } : {}),
      ...(input.body !== undefined ? { body: input.body } : {}),
      ...(input.expiresAt !== undefined ? { expiresAt } : {}),
      ...(input.publishNow !== undefined
        ? { publishedAt: input.publishNow ? new Date() : null }
        : {}),
    };
    await this.prisma.notice.updateMany({
      where: {
        id: noticeId,
        organizationId: context.organizationId,
        propertyId,
      },
      data: noticeUpdate,
    });
    return this.prisma.notice.findFirstOrThrow({
      where: {
        id: noticeId,
        organizationId: context.organizationId,
        propertyId,
      },
    });
  }

  async listLeads(
    propertyId: string,
    query: LeadListQueryDto,
    actorUserId: string,
  ) {
    const context = await this.assertPropertyPermission(
      actorUserId,
      'lead.manage',
      propertyId,
    );
    const search = query.search?.trim();
    const dateTo = query.dateTo ? new Date(query.dateTo) : undefined;
    if (dateTo) dateTo.setDate(dateTo.getDate() + 1);
    const where: Prisma.LeadWhereInput = {
      organizationId: context.organizationId,
      propertyId,
      ...(query.status ? { status: query.status } : {}),
      ...(query.source ? { source: query.source } : {}),
      ...(query.followUpOnly
        ? { followUpAt: { not: null } }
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
              { name: { contains: search, mode: 'insensitive' } },
              { email: { contains: search, mode: 'insensitive' } },
              { phone: { contains: search } },
              { requirement: { contains: search, mode: 'insensitive' } },
            ],
          }
        : {}),
    };
    return paginate(
      query.page,
      query.limit,
      (skip, take) =>
        this.prisma.lead.findMany({
          where,
          include: {
            property: { select: { id: true, name: true } },
            convertedTenant: { select: { id: true } },
          },
          orderBy: [{ createdAt: 'desc' }, { id: 'asc' }],
          skip,
          take,
        }),
      () => this.prisma.lead.count({ where }),
    );
  }

  async createLead(
    propertyId: string,
    input: CreateLeadDto,
    actorUserId: string,
  ) {
    const context = await this.assertPropertyPermission(
      actorUserId,
      'lead.manage',
      propertyId,
    );
    if (!input.email && !input.phone) {
      throw this.invalidInput('An email address or phone number is required');
    }
    return this.prisma.lead.create({
      data: {
        organizationId: context.organizationId,
        propertyId,
        name: input.name,
        email: input.email,
        phone: input.phone,
        notes: input.notes,
        source: input.source ?? 'Other',
        requirement: input.requirement,
        followUpAt: input.followUpAt ? new Date(input.followUpAt) : undefined,
      },
    });
  }

  async updateLead(
    propertyId: string,
    leadId: string,
    input: UpdateLeadDto,
    actorUserId: string,
  ) {
    if (input.status === LeadStatus.CONVERTED) {
      throw this.invalidInput(
        'Use the Convert to Tenant action to convert an enquiry',
      );
    }
    if (
      input.status === undefined &&
      input.notes === undefined &&
      input.name === undefined &&
      input.email === undefined &&
      input.phone === undefined &&
      input.source === undefined &&
      input.requirement === undefined &&
      input.followUpAt === undefined
    ) {
      throw new AppException(
        HttpStatus.BAD_REQUEST,
        AppErrorCode.EMPTY_UPDATE,
        'At least one lead field must be provided',
      );
    }
    const context = await this.assertPropertyPermission(
      actorUserId,
      'lead.manage',
      propertyId,
      undefined,
      true,
    );
    const result = await this.prisma.lead.updateMany({
      where: {
        id: leadId,
        organizationId: context.organizationId,
        propertyId,
      },
      data: {
        ...(input.status !== undefined ? { status: input.status } : {}),
        ...(input.notes !== undefined ? { notes: input.notes } : {}),
        ...(input.name !== undefined ? { name: input.name } : {}),
        ...(input.email !== undefined ? { email: input.email } : {}),
        ...(input.phone !== undefined ? { phone: input.phone } : {}),
        ...(input.source !== undefined ? { source: input.source } : {}),
        ...(input.requirement !== undefined
          ? { requirement: input.requirement }
          : {}),
        ...(input.followUpAt !== undefined
          ? {
              followUpAt: input.followUpAt
                ? new Date(input.followUpAt)
                : null,
            }
          : {}),
      },
    });
    if (result.count !== 1) throw this.notFound();
    return this.prisma.lead.findFirstOrThrow({
      where: {
        id: leadId,
        organizationId: context.organizationId,
        propertyId,
      },
    });
  }

  async listBookings(
    propertyId: string,
    query: OperationsPageQueryDto,
    actorUserId: string,
  ) {
    const context = await this.assertPropertyPermission(
      actorUserId,
      'lead.manage',
      propertyId,
    );
    const where = { organizationId: context.organizationId, propertyId };
    return paginate(
      query.page,
      query.limit,
      (skip, take) =>
        this.prisma.booking.findMany({
          where,
          include: { lead: { select: { id: true, name: true, email: true, phone: true } } },
          orderBy: { createdAt: 'desc' },
          skip,
          take,
        }),
      () => this.prisma.booking.count({ where }),
    );
  }

  async createBooking(
    propertyId: string,
    input: CreateBookingDto,
    actorUserId: string,
  ) {
    const context = await this.assertPropertyPermission(
      actorUserId,
      'lead.manage',
      propertyId,
    );
    if (input.leadId) {
      const lead = await this.prisma.lead.findFirst({
        where: {
          id: input.leadId,
          organizationId: context.organizationId,
          propertyId,
        },
        select: { id: true },
      });
      if (!lead) throw this.notFound();
    }
    return this.prisma.booking.create({
      data: {
        organizationId: context.organizationId,
        propertyId,
        leadId: input.leadId,
        requestedMoveIn: input.requestedMoveIn
          ? new Date(input.requestedMoveIn)
          : undefined,
        notes: input.notes,
      },
    });
  }

  async updateBooking(
    propertyId: string,
    bookingId: string,
    input: UpdateBookingDto,
    actorUserId: string,
  ) {
    if (
      input.status === undefined &&
      input.requestedMoveIn === undefined &&
      input.notes === undefined
    ) {
      throw new AppException(
        HttpStatus.BAD_REQUEST,
        AppErrorCode.EMPTY_UPDATE,
        'At least one booking field must be provided',
      );
    }
    const context = await this.assertPropertyPermission(
      actorUserId,
      'lead.manage',
      propertyId,
      undefined,
      true,
    );
    const existing = await this.prisma.booking.findFirst({
      where: {
        id: bookingId,
        organizationId: context.organizationId,
        propertyId,
      },
      select: { id: true, status: true },
    });
    if (!existing) throw this.notFound();
    if (input.status !== undefined) {
      const transitions: Record<BookingStatus, readonly BookingStatus[]> = {
        PENDING: [BookingStatus.CONFIRMED, BookingStatus.CANCELLED],
        CONFIRMED: [BookingStatus.CANCELLED, BookingStatus.COMPLETED],
        CANCELLED: [],
        COMPLETED: [],
      };
      if (!transitions[existing.status].includes(input.status)) {
        throw this.conflict('Booking status transition is not allowed');
      }
    }
    const data: Prisma.BookingUpdateManyMutationInput = {
      ...(input.status !== undefined ? { status: input.status } : {}),
      ...(input.requestedMoveIn !== undefined
        ? {
            requestedMoveIn: input.requestedMoveIn
              ? new Date(input.requestedMoveIn)
              : null,
          }
        : {}),
      ...(input.notes !== undefined ? { notes: input.notes } : {}),
    };
    const updated = await this.prisma.booking.updateMany({
      where: {
        id: bookingId,
        organizationId: context.organizationId,
        propertyId,
        status: existing.status,
      },
      data,
    });
    if (updated.count !== 1) {
      throw this.conflict('Booking changed; reload and retry');
    }
    return this.prisma.booking.findFirstOrThrow({
      where: {
        id: bookingId,
        organizationId: context.organizationId,
        propertyId,
      },
    });
  }

  async listExpenses(
    propertyId: string,
    query: OperationsPageQueryDto,
    actorUserId: string,
  ) {
    const context = await this.assertPropertyPermission(
      actorUserId,
      'expense.manage',
      propertyId,
    );
    const where = { organizationId: context.organizationId, propertyId };
    return paginate(
      query.page,
      query.limit,
      (skip, take) =>
        this.prisma.expense.findMany({
          where,
          orderBy: [{ incurredAt: 'desc' }, { createdAt: 'desc' }],
          skip,
          take,
        }),
      () => this.prisma.expense.count({ where }),
    );
  }

  async createExpense(
    propertyId: string,
    input: CreateExpenseDto,
    actorUserId: string,
  ) {
    const context = await this.assertPropertyPermission(
      actorUserId,
      'expense.manage',
      propertyId,
    );
    return this.prisma.$transaction(async (transaction) => {
      const expense = await transaction.expense.create({
        data: {
          organizationId: context.organizationId,
          propertyId,
          description: input.description,
          category: input.category,
          amountPaise: BigInt(input.amountPaise),
          incurredAt: new Date(input.incurredAt),
        },
      });
      await transaction.auditEvent.create({
        data: {
          organizationId: context.organizationId,
          propertyId,
          actorUserId,
          action: 'expense.created',
          entityType: 'Expense',
          entityId: expense.id,
          reason: input.reason,
          metadata: { amountPaise: expense.amountPaise.toString(), propertyId },
        },
      });
      return expense;
    });
  }

  async transitionExpense(
    propertyId: string,
    expenseId: string,
    input: ExpenseTransitionDto,
    actorUserId: string,
  ) {
    const context = await this.assertPropertyPermission(
      actorUserId,
      'expense.manage',
      propertyId,
      undefined,
      true,
    );
    return this.prisma.$transaction(async (transaction) => {
      const expense = await transaction.expense.findFirst({
        where: {
          id: expenseId,
          organizationId: context.organizationId,
          propertyId,
        },
      });
      if (!expense) throw this.notFound();
      const transitions: Record<ExpenseStatus, readonly ExpenseStatus[]> = {
        DRAFT: [ExpenseStatus.APPROVED, ExpenseStatus.CANCELLED],
        APPROVED: [ExpenseStatus.PAID, ExpenseStatus.CANCELLED],
        PAID: [],
        CANCELLED: [],
      };
      if (!transitions[expense.status].includes(input.status)) {
        throw this.conflict('Expense status transition is not allowed');
      }
      const updated = await transaction.expense.updateMany({
        where: {
          id: expenseId,
          organizationId: context.organizationId,
          propertyId,
          status: expense.status,
        },
        data: { status: input.status },
      });
      if (updated.count !== 1) {
        throw this.conflict('Expense status changed; reload and retry');
      }
      await transaction.auditEvent.create({
        data: {
          organizationId: context.organizationId,
          propertyId,
          actorUserId,
          action: `expense.${input.status.toLowerCase()}`,
          entityType: 'Expense',
          entityId: expense.id,
          reason: input.reason,
          metadata: {
            fromStatus: expense.status,
            toStatus: input.status,
            amountPaise: expense.amountPaise.toString(),
          },
        },
      });
      return transaction.expense.findFirstOrThrow({
        where: {
          id: expenseId,
          organizationId: context.organizationId,
          propertyId,
        },
      });
    });
  }

  private async assertPropertyPermission(
    actorUserId: string,
    permission: Parameters<PolicyService['can']>[1],
    propertyId: string,
    recordState?: { ownerUserId?: string },
    recordScoped = false,
  ) {
    const context = this.requireTenant();
    await this.requireProperty(propertyId, context);
    if (
      context.roleKey !== 'owner_admin' &&
      context.roleKey !== 'resident' &&
      !context.propertyIds.includes(propertyId)
    ) {
      throw this.notFound();
    }
    const allowed = await this.policy.can(actorUserId, permission, {
      propertyId,
      recordState,
      tenantContext: context,
    });
    if (!allowed) {
      throw recordScoped ? this.notFound() : this.forbidden();
    }
    return context;
  }

  private async requireProperty(
    propertyId: string,
    context: TenantContextValue,
  ) {
    const property = await this.prisma.property.findFirst({
      where: {
        id: propertyId,
        organizationId: context.organizationId,
        isActive: true,
      },
      select: { id: true },
    });
    if (!property) throw this.notFound();
    return property;
  }

  private async residentTenant(
    actorUserId: string,
    propertyId: string,
    context: TenantContextValue,
  ) {
    const tenant = await this.prisma.tenant.findFirst({
      where: {
        organizationId: context.organizationId,
        propertyId,
        userId: actorUserId,
        isActive: true,
      },
      select: { id: true },
    });
    if (!tenant) throw this.notFound();
    return tenant;
  }

  private validateExpiry(expiresAt: Date | null): void {
    if (expiresAt && expiresAt <= new Date()) {
      throw this.invalidInput('Notice expiry must be in the future');
    }
  }

  private requireTenant(): TenantContextValue {
    const context = this.tenantContext.current();
    if (!context) throw this.forbidden();
    return context;
  }

  private notFound(): AppException {
    return new AppException(
      HttpStatus.NOT_FOUND,
      AppErrorCode.NOT_FOUND,
      'Resource not found',
    );
  }

  private forbidden(): AppException {
    return new AppException(
      HttpStatus.FORBIDDEN,
      AppErrorCode.FORBIDDEN,
      'Permission denied',
    );
  }

  private invalidInput(message: string): AppException {
    return new AppException(
      HttpStatus.BAD_REQUEST,
      AppErrorCode.VALIDATION_FAILED,
      message,
    );
  }

  private conflict(message: string): AppException {
    return new AppException(
      HttpStatus.CONFLICT,
      AppErrorCode.RESOURCE_IN_USE,
      message,
    );
  }
}
