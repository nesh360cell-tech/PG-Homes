import { HttpStatus, Injectable } from '@nestjs/common';
import {
  Prisma,
  SupportTicketPriority,
  SupportTicketStatus,
} from "../prisma/generated-prisma";
import { AppErrorCode } from '../common/app-error-codes';
import { AppException } from '../common/app-exception';
import { Page, paginate } from '../common/pagination';
import { PolicyService } from '../authorization/policy.service';
import { PrismaService } from '../prisma/prisma.service';
import { TenantContextService, TenantContextValue } from '../tenant/tenant-context.service';
import {
  ChangeSupportTicketStatusDto,
  CreateSupportTicketDto,
  CreateSupportTicketMessageDto,
  SuperAdminSupportTicketQueryDto,
  SupportTicketQueryDto,
} from './dto/support-ticket.dto';

const ticketInclude = {
  creator: { select: { id: true, name: true } },
  messages: {
    include: { creator: { select: { id: true, name: true } } },
    orderBy: { createdAt: 'asc' as const },
  },
} satisfies Prisma.SupportTicketInclude;

@Injectable()
export class SupportTicketsService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly tenantContext: TenantContextService,
    private readonly policy: PolicyService,
  ) {}

  async listOrganizationTickets(
    query: SupportTicketQueryDto,
    actorUserId: string,
  ): Promise<Page<unknown>> {
    const context = await this.requireOwner(
      actorUserId,
      'support.ticket.read',
    );
    const where: Prisma.SupportTicketWhereInput = {
      organizationId: context.organizationId,
      ...(query.status ? { status: query.status } : {}),
      ...(query.priority ? { priority: query.priority } : {}),
    };
    return paginate(
      query.page,
      query.limit,
      (skip, take) =>
        this.prisma.supportTicket.findMany({
          where,
          include: ticketInclude,
          orderBy: [{ updatedAt: 'desc' }, { id: 'desc' }],
          skip,
          take,
        }),
      () => this.prisma.supportTicket.count({ where }),
    );
  }

  async createOrganizationTicket(
    input: CreateSupportTicketDto,
    actorUserId: string,
  ) {
    const context = await this.requireOwner(
      actorUserId,
      'support.ticket.create',
    );
    return this.prisma.$transaction(async (transaction) => {
      const ticket = await transaction.supportTicket.create({
        data: {
          organizationId: context.organizationId,
          createdBy: actorUserId,
          subject: input.subject,
          priority: input.priority ?? SupportTicketPriority.NORMAL,
        },
      });
      await transaction.supportTicketMessage.create({
        data: {
          organizationId: context.organizationId,
          ticketId: ticket.id,
          createdBy: actorUserId,
          body: input.message,
        },
      });
      return transaction.supportTicket.findUniqueOrThrow({
        where: { id: ticket.id },
        include: ticketInclude,
      });
    });
  }

  async replyOrganizationTicket(
    ticketId: string,
    input: CreateSupportTicketMessageDto,
    actorUserId: string,
  ) {
    const context = await this.requireOwner(
      actorUserId,
      'support.ticket.reply',
    );
    const ticket = await this.prisma.supportTicket.findFirst({
      where: { id: ticketId, organizationId: context.organizationId },
      select: { id: true },
    });
    if (!ticket) throw this.notFound();
    await this.prisma.supportTicketMessage.create({
      data: {
        organizationId: context.organizationId,
        ticketId: ticket.id,
        createdBy: actorUserId,
        body: input.body,
      },
    });
    return this.prisma.supportTicket.findUniqueOrThrow({
      where: { id: ticket.id },
      include: ticketInclude,
    });
  }

  async listAllTickets(
    query: SuperAdminSupportTicketQueryDto,
    actorUserId: string,
  ): Promise<Page<unknown>> {
    await this.requireSuperAdmin(actorUserId);
    const where: Prisma.SupportTicketWhereInput = {
      ...(query.organizationId
        ? { organizationId: query.organizationId }
        : {}),
      ...(query.status ? { status: query.status } : {}),
      ...(query.priority ? { priority: query.priority } : {}),
    };
    return paginate(
      query.page,
      query.limit,
      (skip, take) =>
        this.prisma.supportTicket.findMany({
          where,
          include: {
            ...ticketInclude,
            organization: { select: { id: true, name: true, slug: true } },
          },
          orderBy: [{ updatedAt: 'desc' }, { id: 'desc' }],
          skip,
          take,
        }),
      () => this.prisma.supportTicket.count({ where }),
    );
  }

  async replyAsSuperAdmin(
    ticketId: string,
    input: CreateSupportTicketMessageDto,
    actorUserId: string,
  ) {
    await this.requireSuperAdmin(actorUserId);
    const ticket = await this.prisma.supportTicket.findUnique({
      where: { id: ticketId },
      select: { id: true, organizationId: true },
    });
    if (!ticket) throw this.notFound();
    await this.prisma.supportTicketMessage.create({
      data: {
        organizationId: ticket.organizationId,
        ticketId: ticket.id,
        createdBy: actorUserId,
        body: input.body,
      },
    });
    return this.prisma.supportTicket.findUniqueOrThrow({
      where: { id: ticket.id },
      include: {
        ...ticketInclude,
        organization: { select: { id: true, name: true, slug: true } },
      },
    });
  }

  async changeStatus(
    ticketId: string,
    input: ChangeSupportTicketStatusDto,
    actorUserId: string,
  ) {
    await this.requireSuperAdmin(actorUserId);
    return this.prisma.$transaction(async (transaction) => {
      await transaction.$queryRaw`
        SELECT "id" FROM "SupportTicket" WHERE "id" = ${ticketId} FOR UPDATE
      `;
      const current = await transaction.supportTicket.findUnique({
        where: { id: ticketId },
        select: {
          id: true,
          organizationId: true,
          status: true,
        },
      });
      if (!current) throw this.notFound();
      if (current.status === input.status) {
        return transaction.supportTicket.findUniqueOrThrow({
          where: { id: current.id },
          include: ticketInclude,
        });
      }

      const updated = await transaction.supportTicket.update({
        where: { id: current.id },
        data: { status: input.status },
        include: ticketInclude,
      });
      await transaction.auditEvent.create({
        data: {
          organizationId: current.organizationId,
          actorUserId,
          action: 'support_ticket.status_changed',
          entityType: 'SupportTicket',
          entityId: current.id,
          reason: input.reason,
          metadata: {
            oldValue: { status: current.status },
            newValue: { status: input.status },
          },
        },
      });
      return updated;
    });
  }

  private async requireOwner(
    actorUserId: string,
    permission: 'support.ticket.create' | 'support.ticket.read' | 'support.ticket.reply',
  ): Promise<TenantContextValue> {
    const context = this.tenantContext.current();
    if (!context || context.userId !== actorUserId || context.roleKey !== 'owner_admin') {
      throw this.forbidden();
    }
    if (
      !(await this.policy.can(actorUserId, permission, {
        tenantContext: context,
      }))
    ) {
      throw this.forbidden();
    }
    return context;
  }

  private async requireSuperAdmin(actorUserId: string): Promise<void> {
    const user = await this.prisma.user.findFirst({
      where: { id: actorUserId, isActive: true, isSuperAdmin: true },
      select: { id: true },
    });
    if (!user) throw this.forbidden();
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
