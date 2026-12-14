import 'reflect-metadata';
import { randomUUID } from 'node:crypto';
import { AuditEventsController } from './audit-events.controller';
import {
  AuditEventsQueryDto,
} from './dto/audit-events-query.dto';
import { AuditEventsService } from './audit-events.service';
import { REQUIRE_PERMISSION_METADATA } from '../authorization/require-permission.decorator';
import { PolicyService } from '../authorization/policy.service';
import { PrismaService } from '../prisma/prisma.service';
import { TenantContextService, TenantContextValue } from '../tenant/tenant-context.service';

const testDatabaseUrl = process.env.TEST_DATABASE_URL;
const describeIntegration = testDatabaseUrl ? describe : describe.skip;

describeIntegration('Audit events PostgreSQL integration', () => {
  let prisma: PrismaService | undefined;
  let organizationIds: string[];
  let propertyIds: string[];
  let userId: string;
  let tenantContext: TenantContextService;
  let service: AuditEventsService;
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
    service = new AuditEventsService(
      prisma,
      tenantContext,
      { can } as unknown as PolicyService,
    );

    const suffix = randomUUID();
    const organizationA = await prisma.organization.create({
      data: {
        name: `Audit scope A ${suffix}`,
        slug: `audit-scope-a-${suffix}`,
      },
      select: { id: true },
    });
    const organizationB = await prisma.organization.create({
      data: {
        name: `Audit scope B ${suffix}`,
        slug: `audit-scope-b-${suffix}`,
      },
      select: { id: true },
    });
    organizationIds = [organizationA.id, organizationB.id];

    const user = await prisma.user.create({
      data: {
        email: `audit-${suffix}@example.test`,
        name: 'Audit Test User',
        passwordHash: 'not-used-by-this-test',
      },
      select: { id: true },
    });
    userId = user.id;

    const properties = await Promise.all(
      [
        { organizationId: organizationA.id, name: `Audit A1 ${suffix}` },
        { organizationId: organizationA.id, name: `Audit A2 ${suffix}` },
        { organizationId: organizationB.id, name: `Audit B1 ${suffix}` },
      ].map((data) =>
        prisma!.property.create({ data, select: { id: true } }),
      ),
    );
    propertyIds = properties.map(({ id }) => id);

    const createdAt = new Date('2026-11-20T12:00:00.000Z');
    await prisma.auditEvent.createMany({
      data: [
        {
          organizationId: organizationA.id,
          propertyId: propertyIds[0],
          actorUserId: userId,
          action: 'payment.refund',
          entityType: 'Payment',
          entityId: 'payment-a1',
          reason: 'Approved refund',
          metadata: {
            oldValue: {
              passwordHash: 'do-not-return',
              amountPaise: 1000,
            },
            newValue: {
              status: 'REFUNDED',
              accessToken: 'do-not-return',
              apiKey: 'do-not-return',
              email: 'tenant@example.test',
            },
          },
          createdAt,
        },
        {
          organizationId: organizationA.id,
          propertyId: propertyIds[1],
          actorUserId: userId,
          action: 'staff.invited',
          entityType: 'Staff',
          entityId: 'staff-a2',
          metadata: { newValue: { name: 'Visible' } },
          createdAt: new Date('2026-11-21T12:00:00.000Z'),
        },
        {
          organizationId: organizationB.id,
          propertyId: propertyIds[2],
          actorUserId: userId,
          action: 'payment.refund',
          entityType: 'Payment',
          entityId: 'payment-b1',
          createdAt,
        },
      ],
    });
  });

  afterAll(async () => {
    if (!prisma) return;
    try {
      if (organizationIds?.length) {
        await prisma.auditEvent.deleteMany({
          where: { organizationId: { in: organizationIds } },
        });
        await prisma.property.deleteMany({
          where: { id: { in: propertyIds } },
        });
        await prisma.organization.deleteMany({
          where: { id: { in: organizationIds } },
        });
      }
      if (userId) await prisma.user.delete({ where: { id: userId } });
    } finally {
      await prisma.$disconnect();
    }
  });

  it('requires audit.read on the endpoint and denies a caller missing the permission', async () => {
    const requirement = Reflect.getMetadata(
      REQUIRE_PERMISSION_METADATA,
      AuditEventsController.prototype.list,
    ) as { permission?: string } | undefined;
    expect(requirement?.permission).toBe('audit.read');
    const summaryRequirement = Reflect.getMetadata(
      REQUIRE_PERMISSION_METADATA,
      AuditEventsController.prototype.summary,
    ) as { permission?: string } | undefined;
    expect(summaryRequirement?.permission).toBe('audit.read');

    const context: TenantContextValue = {
      userId,
      membershipId: 'audit-manager-membership',
      roleId: 'audit-manager-role',
      organizationId: organizationIds[0],
      roleKey: 'manager',
      propertyIds: [propertyIds[0]],
    };
    const actualPolicy = new PolicyService(prisma!, tenantContext);
    await expect(
      actualPolicy.can(userId, 'audit.read', { tenantContext: context }),
    ).resolves.toBe(false);

    can.mockResolvedValue(false);
    await expect(
      tenantContext.run(context, () =>
        service.list(userId, new AuditEventsQueryDto()),
      ),
    ).rejects.toMatchObject({
      status: 403,
      response: { code: 'FORBIDDEN' },
    });
    can.mockResolvedValue(true);
  });

  it('filters by date, actor, action, and entity type within assigned property scope', async () => {
    const context: TenantContextValue = {
      userId,
      membershipId: 'audit-manager-membership',
      roleId: 'audit-manager-role',
      organizationId: organizationIds[0],
      roleKey: 'manager',
      propertyIds: [propertyIds[0]],
    };
    const query = Object.assign(new AuditEventsQueryDto(), {
      from: '2026-11-20T00:00:00.000Z',
      to: '2026-11-20T23:59:59.999Z',
      actorUserId: userId,
      action: 'payment.refund',
      entityType: 'Payment',
    });
    const result = await tenantContext.run(context, () =>
      service.list(userId, query),
    );

    expect(result.total).toBe(1);
    expect(result.data).toHaveLength(1);
    expect(result.data[0]).toMatchObject({
      organizationId: organizationIds[0],
      propertyId: propertyIds[0],
      actorUserId: userId,
    });
    expect(result.data[0].metadata).toEqual({
      oldValue: {
        passwordHash: '[REDACTED]',
        amountPaise: 1000,
      },
      newValue: {
        status: 'REFUNDED',
        accessToken: '[REDACTED]',
        apiKey: '[REDACTED]',
        email: '[REDACTED]',
      },
    });
  });

  it('limits non-owners to assigned properties and lets owners see their organization only', async () => {
    const managerContext: TenantContextValue = {
      userId,
      membershipId: 'audit-manager-membership',
      roleId: 'audit-manager-role',
      organizationId: organizationIds[0],
      roleKey: 'manager',
      propertyIds: [propertyIds[0]],
    };
    const managerResult = await tenantContext.run(managerContext, () =>
      service.list(userId, new AuditEventsQueryDto()),
    );
    expect(managerResult.data).toHaveLength(1);
    expect(managerResult.data[0].propertyId).toBe(propertyIds[0]);

    const ownerContext: TenantContextValue = {
      ...managerContext,
      roleKey: 'owner_admin',
      propertyIds: [],
    };
    const ownerResult = await tenantContext.run(ownerContext, () =>
      service.list(userId, new AuditEventsQueryDto()),
    );
    expect(ownerResult.data).toHaveLength(2);
    expect(ownerResult.data.every((event) => event.organizationId === organizationIds[0])).toBe(
      true,
    );
  });
});
