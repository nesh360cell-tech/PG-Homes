import { HttpStatus, Injectable } from '@nestjs/common';
import {
  AllocationStatus,
  BookingStatus,
  ComplaintStatus,
  ExpenseStatus,
  InvoiceStatus,
  Prisma,
  SubscriptionStatus,
} from "../prisma/generated-prisma";
import { AppErrorCode } from '../common/app-error-codes';
import { AppException } from '../common/app-exception';
import { Page, paginate } from '../common/pagination';
import { PrismaService } from '../prisma/prisma.service';
import {
  CancelSubscriptionDto,
  CreatePlanDto,
  CreateSubscriptionDto,
  OrganizationQueryDto,
  OrganizationStatusDto,
  PlanQueryDto,
  SubscriptionQueryDto,
  UpdatePlanDto,
  UsageQueryDto,
} from './dto/super-admin.dto';

@Injectable()
export class SuperAdminService {
  constructor(private readonly prisma: PrismaService) {}

  async listOrganizations(query: OrganizationQueryDto, actorUserId: string) {
    await this.requireSuperAdmin(actorUserId);
    const where: Prisma.OrganizationWhereInput = query.search
      ? {
          OR: [
            { name: { contains: query.search, mode: 'insensitive' } },
            { slug: { contains: query.search, mode: 'insensitive' } },
          ],
        }
      : {};
    return paginate(
      query.page,
      query.limit,
      (skip, take) =>
        this.prisma.organization.findMany({
          where,
          include: {
            _count: {
              select: { properties: true, memberships: true, tenants: true },
            },
          },
          orderBy: { createdAt: 'desc' },
          skip,
          take,
        }),
      () => this.prisma.organization.count({ where }),
    );
  }

  async getOrganization(organizationId: string, actorUserId: string) {
    await this.requireSuperAdmin(actorUserId);
    const organization = await this.prisma.organization.findUnique({
      where: { id: organizationId },
      include: {
        _count: {
          select: { properties: true, memberships: true, tenants: true },
        },
        subscriptions: {
          include: { plan: true },
          orderBy: { createdAt: 'desc' },
          take: 10,
        },
      },
    });
    if (!organization) throw this.notFound();
    return organization;
  }

  async updateOrganizationStatus(
    organizationId: string,
    input: OrganizationStatusDto,
    actorUserId: string,
  ) {
    await this.requireSuperAdmin(actorUserId);
    return this.prisma.$transaction(async (transaction) => {
      const current = await transaction.organization.findUnique({
        where: { id: organizationId },
        select: { id: true, isActive: true },
      });
      if (!current) throw this.notFound();
      const updated = await transaction.organization.update({
        where: { id: current.id },
        data: { isActive: input.isActive },
      });
      await transaction.auditEvent.create({
        data: {
          organizationId,
          actorUserId,
          action: input.isActive
            ? 'organization.activated'
            : 'organization.deactivated',
          entityType: 'Organization',
          entityId: organizationId,
          reason: input.reason,
          metadata: { fromIsActive: current.isActive, toIsActive: input.isActive },
        },
      });
      return updated;
    });
  }

  async listPlans(query: PlanQueryDto, actorUserId: string) {
    await this.requireSuperAdmin(actorUserId);
    const where =
      query.isActive === undefined ? {} : { isActive: query.isActive };
    return paginate(
      query.page,
      query.limit,
      (skip, take) =>
        this.prisma.plan.findMany({
          where,
          include: { _count: { select: { subscriptions: true } } },
          orderBy: { createdAt: 'desc' },
          skip,
          take,
        }),
      () => this.prisma.plan.count({ where }),
    );
  }

  async createPlan(input: CreatePlanDto, actorUserId: string) {
    await this.requireSuperAdmin(actorUserId);
    try {
      return await this.prisma.plan.create({
        data: {
          key: input.key,
          name: input.name,
          description: input.description,
          pricePaise: BigInt(input.pricePaise),
          currency: input.currency ?? 'INR',
          interval: input.interval,
          isActive: input.isActive ?? true,
        },
      });
    } catch (error) {
      if (this.isUniqueViolation(error)) {
        throw new AppException(
          HttpStatus.CONFLICT,
          AppErrorCode.DUPLICATE_RESOURCE,
          'A plan with this key already exists',
        );
      }
      throw error;
    }
  }

  async updatePlan(
    planId: string,
    input: UpdatePlanDto,
    actorUserId: string,
  ) {
    await this.requireSuperAdmin(actorUserId);
    const data: Prisma.PlanUpdateInput = {
      ...(input.name !== undefined ? { name: input.name } : {}),
      ...(input.description !== undefined
        ? { description: input.description }
        : {}),
      ...(input.pricePaise !== undefined
        ? { pricePaise: BigInt(input.pricePaise) }
        : {}),
      ...(input.currency !== undefined ? { currency: input.currency } : {}),
      ...(input.interval !== undefined ? { interval: input.interval } : {}),
      ...(input.isActive !== undefined ? { isActive: input.isActive } : {}),
    };
    if (Object.keys(data).length === 0) {
      throw new AppException(
        HttpStatus.BAD_REQUEST,
        AppErrorCode.EMPTY_UPDATE,
        'At least one plan field must be provided',
      );
    }
    if (
      input.pricePaise !== undefined ||
      input.currency !== undefined ||
      input.interval !== undefined
    ) {
      const subscriptionCount = await this.prisma.subscription.count({
        where: { planId },
      });
      if (subscriptionCount > 0) {
        throw this.conflict(
          'Plan billing terms cannot change after subscriptions have used the plan',
        );
      }
    }
    try {
      const result = await this.prisma.plan.updateMany({
        where: { id: planId },
        data,
      });
      if (result.count !== 1) throw this.notFound();
      return this.prisma.plan.findUniqueOrThrow({ where: { id: planId } });
    } catch (error) {
      if (this.isUniqueViolation(error)) {
        throw new AppException(
          HttpStatus.CONFLICT,
          AppErrorCode.DUPLICATE_RESOURCE,
          'Plan update conflicts with an existing plan',
        );
      }
      throw error;
    }
  }

  async listSubscriptions(
    query: SubscriptionQueryDto,
    actorUserId: string,
  ) {
    await this.requireSuperAdmin(actorUserId);
    const where: Prisma.SubscriptionWhereInput = {
      ...(query.organizationId
        ? { organizationId: query.organizationId }
        : {}),
      ...(query.status ? { status: query.status } : {}),
    };
    return paginate(
      query.page,
      query.limit,
      (skip, take) =>
        this.prisma.subscription.findMany({
          where,
          include: {
            organization: { select: { id: true, name: true, slug: true } },
            plan: true,
          },
          orderBy: { createdAt: 'desc' },
          skip,
          take,
        }),
      () => this.prisma.subscription.count({ where }),
    );
  }

  async createSubscription(
    input: CreateSubscriptionDto,
    actorUserId: string,
  ) {
    await this.requireSuperAdmin(actorUserId);
    return this.prisma.$transaction(async (transaction) => {
      await transaction.$queryRaw`
        SELECT "id" FROM "Organization"
        WHERE "id" = ${input.organizationId}
        FOR UPDATE
      `;
      const [organization, plan] = await Promise.all([
        transaction.organization.findUnique({
          where: { id: input.organizationId },
          select: { id: true },
        }),
        transaction.plan.findUnique({
          where: { id: input.planId },
          select: { id: true, isActive: true },
        }),
      ]);
      if (!organization || !plan) throw this.notFound();
      if (!plan.isActive) {
        throw this.conflict('An inactive plan cannot be assigned');
      }
      const current = await transaction.subscription.findFirst({
        where: {
          organizationId: organization.id,
          status: {
            in: [SubscriptionStatus.ACTIVE, SubscriptionStatus.PAST_DUE],
          },
        },
        select: { id: true },
      });
      if (current) {
        throw this.conflict(
          'The organization already has an active subscription',
        );
      }
      const subscription = await transaction.subscription.create({
        data: {
          organizationId: organization.id,
          planId: plan.id,
          status: SubscriptionStatus.ACTIVE,
          startedAt: new Date(),
        },
        include: {
          organization: { select: { id: true, name: true, slug: true } },
          plan: true,
        },
      });
      await transaction.auditEvent.create({
        data: {
          organizationId: organization.id,
          actorUserId,
          action: 'subscription.created',
          entityType: 'Subscription',
          entityId: subscription.id,
          reason: input.reason,
          metadata: { planId: plan.id },
        },
      });
      return subscription;
    });
  }

  async cancelSubscription(
    subscriptionId: string,
    input: CancelSubscriptionDto,
    actorUserId: string,
  ) {
    await this.requireSuperAdmin(actorUserId);
    return this.prisma.$transaction(async (transaction) => {
      await transaction.$queryRaw`
        SELECT "id" FROM "Subscription"
        WHERE "id" = ${subscriptionId}
        FOR UPDATE
      `;
      const subscription = await transaction.subscription.findUnique({
        where: { id: subscriptionId },
        select: { id: true, organizationId: true, status: true },
      });
      if (!subscription) throw this.notFound();
      if (
        subscription.status !== SubscriptionStatus.ACTIVE &&
        subscription.status !== SubscriptionStatus.PAST_DUE
      ) {
        throw this.conflict('Subscription is not active');
      }
      const now = new Date();
      const updated = await transaction.subscription.update({
        where: { id: subscription.id },
        data: {
          status: SubscriptionStatus.CANCELLED,
          cancelledAt: now,
          endsAt: now,
        },
        include: {
          organization: { select: { id: true, name: true, slug: true } },
          plan: true,
        },
      });
      await transaction.auditEvent.create({
        data: {
          organizationId: subscription.organizationId,
          actorUserId,
          action: 'subscription.cancelled',
          entityType: 'Subscription',
          entityId: subscription.id,
          reason: input.reason,
          metadata: { fromStatus: subscription.status },
        },
      });
      return updated;
    });
  }

  async usage(query: UsageQueryDto, actorUserId: string) {
    await this.requireSuperAdmin(actorUserId);
    const where = query.organizationId
      ? { id: query.organizationId }
      : undefined;
    if (query.organizationId) {
      const organization = await this.prisma.organization.findUnique({
        where: { id: query.organizationId },
        select: { id: true },
      });
      if (!organization) throw this.notFound();
    }
    const [organizations, total] = await Promise.all([
      this.prisma.organization.findMany({
        where,
        select: { id: true, name: true, slug: true, isActive: true },
        orderBy: { createdAt: 'desc' },
        skip: (query.page - 1) * query.limit,
        take: query.limit,
      }),
      query.organizationId
        ? Promise.resolve(1)
        : this.prisma.organization.count(),
    ]);
    const data = await Promise.all(
      organizations.map(async (organization) => {
        const [
          propertyCount,
          activeBedCount,
          activeTenantCount,
          activeAllocationCount,
          activeMembershipCount,
          leadCount,
          activeBookingCount,
          openComplaintCount,
          outstandingInvoiceCount,
          activeSubscriptionCount,
        ] = await Promise.all([
          this.prisma.property.count({
            where: { organizationId: organization.id, isActive: true },
          }),
          this.prisma.bed.count({
            where: { organizationId: organization.id, isActive: true },
          }),
          this.prisma.tenant.count({
            where: { organizationId: organization.id, isActive: true },
          }),
          this.prisma.allocation.count({
            where: {
              organizationId: organization.id,
              status: AllocationStatus.ACTIVE,
            },
          }),
          this.prisma.userMembership.count({
            where: { organizationId: organization.id, isActive: true },
          }),
          this.prisma.lead.count({
            where: { organizationId: organization.id },
          }),
          this.prisma.booking.count({
            where: {
              organizationId: organization.id,
              status: {
                in: [BookingStatus.PENDING, BookingStatus.CONFIRMED],
              },
            },
          }),
          this.prisma.complaint.count({
            where: {
              organizationId: organization.id,
              status: {
                in: [ComplaintStatus.OPEN, ComplaintStatus.IN_PROGRESS],
              },
            },
          }),
          this.prisma.invoice.count({
            where: {
              organizationId: organization.id,
              status: {
                in: [
                  InvoiceStatus.ISSUED,
                  InvoiceStatus.PARTIALLY_PAID,
                  InvoiceStatus.OVERDUE,
                ],
              },
            },
          }),
          this.prisma.subscription.count({
            where: {
              organizationId: organization.id,
              status: SubscriptionStatus.ACTIVE,
            },
          }),
        ]);
        return {
          ...organization,
          propertyCount,
          activeBedCount,
          activeTenantCount,
          activeAllocationCount,
          activeMembershipCount,
          leadCount,
          activeBookingCount,
          openComplaintCount,
          outstandingInvoiceCount,
          activeSubscriptionCount,
        };
      }),
    );
    return {
      data,
      page: query.page,
      limit: query.limit,
      total,
      totalPages: Math.ceil(total / query.limit),
    };
  }

  private async requireSuperAdmin(actorUserId: string): Promise<void> {
    const user = await this.prisma.user.findFirst({
      where: { id: actorUserId, isActive: true, isSuperAdmin: true },
      select: { id: true },
    });
    if (!user) {
      throw new AppException(
        HttpStatus.FORBIDDEN,
        AppErrorCode.FORBIDDEN,
        'Super administrator access is required',
      );
    }
  }

  private notFound(): AppException {
    return new AppException(
      HttpStatus.NOT_FOUND,
      AppErrorCode.NOT_FOUND,
      'Resource not found',
    );
  }

  private conflict(message: string): AppException {
    return new AppException(
      HttpStatus.CONFLICT,
      AppErrorCode.RESOURCE_IN_USE,
      message,
    );
  }

  private isUniqueViolation(error: unknown): boolean {
    return (
      typeof error === 'object' &&
      error !== null &&
      'code' in error &&
      error.code === 'P2002'
    );
  }
}
