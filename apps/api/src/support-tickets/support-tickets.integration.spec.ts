import 'reflect-metadata';
import { randomUUID } from 'node:crypto';
import {
  SupportTicketPriority,
  SupportTicketStatus,
} from "../prisma/generated-prisma";
import { PolicyService } from '../authorization/policy.service';
import { PrismaService } from '../prisma/prisma.service';
import { TenantContextService, TenantContextValue } from '../tenant/tenant-context.service';
import { SupportTicketsService } from './support-tickets.service';
import {
  ChangeSupportTicketStatusDto,
  CreateSupportTicketDto,
  CreateSupportTicketMessageDto,
} from './dto/support-ticket.dto';

const testDatabaseUrl = process.env.TEST_DATABASE_URL;
const describeIntegration = testDatabaseUrl ? describe : describe.skip;

describeIntegration('Support tickets PostgreSQL integration', () => {
  let prisma: PrismaService | undefined;
  let service: SupportTicketsService;
  let tenantContext: TenantContextService;
  let organizationIds: string[];
  let userIds: string[];
  let ownerA: TenantContextValue;
  let ownerB: TenantContextValue;
  const can = jest.fn();

  beforeAll(async () => {
    if (!testDatabaseUrl) {
      throw new Error('TEST_DATABASE_URL is required for this integration suite');
    }
    const databaseName = decodeURIComponent(
      new URL(testDatabaseUrl).pathname.replace(/^\/+/, ''),
    );
    if (!/(^|[_-])test($|[_-])/i.test(databaseName)) {
      throw new Error(
        'TEST_DATABASE_URL must point to a dedicated database with "test" in its name',
      );
    }
    process.env.DATABASE_URL = testDatabaseUrl;
    prisma = new PrismaService();
    await prisma.$connect();

    tenantContext = new TenantContextService();
    can.mockResolvedValue(true);
    service = new SupportTicketsService(
      prisma,
      tenantContext,
      { can } as unknown as PolicyService,
    );

    const suffix = randomUUID();
    const organizations = await Promise.all(
      ['A', 'B'].map((name) =>
        prisma!.organization.create({
          data: {
            name: `Support ${name} ${suffix}`,
            slug: `support-${name.toLowerCase()}-${suffix}`,
          },
          select: { id: true },
        }),
      ),
    );
    organizationIds = organizations.map(({ id }) => id);

    const users = await Promise.all([
      prisma.user.create({
        data: {
          email: `support-owner-a-${suffix}@example.test`,
          name: 'Support Owner A',
          passwordHash: 'not-used-by-this-test',
        },
        select: { id: true },
      }),
      prisma.user.create({
        data: {
          email: `support-owner-b-${suffix}@example.test`,
          name: 'Support Owner B',
          passwordHash: 'not-used-by-this-test',
        },
        select: { id: true },
      }),
      prisma.user.create({
        data: {
          email: `support-admin-${suffix}@example.test`,
          name: 'Support Super Admin',
          passwordHash: 'not-used-by-this-test',
          isSuperAdmin: true,
        },
        select: { id: true },
      }),
    ]);
    userIds = users.map(({ id }) => id);
    ownerA = {
      userId: userIds[0],
      membershipId: 'support-owner-a-membership',
      roleId: 'support-owner-a-role',
      organizationId: organizationIds[0],
      roleKey: 'owner_admin',
      propertyIds: [],
    };
    ownerB = {
      ...ownerA,
      userId: userIds[1],
      membershipId: 'support-owner-b-membership',
      roleId: 'support-owner-b-role',
      organizationId: organizationIds[1],
    };
  });

  afterAll(async () => {
    if (!prisma) return;
    try {
      if (organizationIds?.length) {
        await prisma.supportTicketMessage.deleteMany({
          where: { organizationId: { in: organizationIds } },
        });
        await prisma.supportTicket.deleteMany({
          where: { organizationId: { in: organizationIds } },
        });
        await prisma.auditEvent.deleteMany({
          where: { organizationId: { in: organizationIds } },
        });
        await prisma.organization.deleteMany({
          where: { id: { in: organizationIds } },
        });
      }
      if (userIds?.length) {
        await prisma.user.deleteMany({ where: { id: { in: userIds } } });
      }
    } finally {
      await prisma.$disconnect();
    }
  });

  it('scopes owner tickets by organization and exposes super-admin replies and status audits', async () => {
    const ticketA = await tenantContext.run(ownerA, () =>
      service.createOrganizationTicket(
        Object.assign(new CreateSupportTicketDto(), {
          subject: 'Payment callback discrepancy',
          message: 'A payment callback is delayed.',
          priority: SupportTicketPriority.HIGH,
        }),
        ownerA.userId,
      ),
    );
    const ticketB = await tenantContext.run(ownerB, () =>
      service.createOrganizationTicket(
        Object.assign(new CreateSupportTicketDto(), {
          subject: 'Booking support',
          message: 'Please help with a booking.',
        }),
        ownerB.userId,
      ),
    );

    const ownerList = await tenantContext.run(ownerA, () =>
      service.listOrganizationTickets(
        { page: 1, limit: 20 },
        ownerA.userId,
      ),
    );
    expect(ownerList.data).toHaveLength(1);
    expect(ownerList.data[0]).toMatchObject({ id: ticketA.id });
    await expect(
      tenantContext.run(ownerA, () =>
        service.replyOrganizationTicket(
          ticketB.id,
          Object.assign(new CreateSupportTicketMessageDto(), {
            body: 'Cross-organization reply',
          }),
          ownerA.userId,
        ),
      ),
    ).rejects.toMatchObject({
      status: 404,
      response: { code: 'NOT_FOUND' },
    });

    const allTickets = await service.listAllTickets(
      { page: 1, limit: 20 },
      userIds[2],
    );
    expect(allTickets.data).toHaveLength(2);

    await service.replyAsSuperAdmin(
      ticketA.id,
      Object.assign(new CreateSupportTicketMessageDto(), {
        body: 'We are investigating.',
      }),
      userIds[2],
    );
    const updated = await service.changeStatus(
      ticketA.id,
      Object.assign(new ChangeSupportTicketStatusDto(), {
        status: SupportTicketStatus.IN_PROGRESS,
        reason: 'Support agent started investigation',
      }),
      userIds[2],
    );
    expect(updated.status).toBe(SupportTicketStatus.IN_PROGRESS);

    const audit = await prisma!.auditEvent.findFirstOrThrow({
      where: {
        organizationId: organizationIds[0],
        entityType: 'SupportTicket',
        entityId: ticketA.id,
      },
    });
    expect(audit).toMatchObject({
      actorUserId: userIds[2],
      action: 'support_ticket.status_changed',
      reason: 'Support agent started investigation',
    });
    expect(updated.messages).toHaveLength(2);
  });

  it('requires owner role and the support-ticket permission to create tickets', async () => {
    const managerContext: TenantContextValue = {
      ...ownerA,
      roleKey: 'manager',
    };
    await expect(
      tenantContext.run(managerContext, () =>
        service.createOrganizationTicket(
          Object.assign(new CreateSupportTicketDto(), {
            subject: 'Should not create',
            message: 'Denied',
          }),
          managerContext.userId,
        ),
      ),
    ).rejects.toMatchObject({ status: 403 });

    const actualPolicy = new PolicyService(prisma!, tenantContext);
    await expect(
      actualPolicy.can(ownerA.userId, 'support.ticket.create', {
        tenantContext: {
          ...ownerA,
          roleId: 'support-owner-without-grant',
        },
      }),
    ).resolves.toBe(false);

    can.mockResolvedValue(false);
    await expect(
      tenantContext.run(ownerA, () =>
        service.createOrganizationTicket(
          Object.assign(new CreateSupportTicketDto(), {
            subject: 'Permission denied',
            message: 'Denied',
          }),
          ownerA.userId,
        ),
      ),
    ).rejects.toMatchObject({ status: 403 });
    can.mockResolvedValue(true);
  });
});
