import 'reflect-metadata';
import { randomUUID } from 'node:crypto';
import { PrismaService } from '../prisma/prisma.service';
import { TenantContextService } from './tenant-context.service';
import { TenantPrismaService } from './tenant-prisma.service';

const testDatabaseUrl = process.env.TEST_DATABASE_URL;
const describeIntegration = testDatabaseUrl ? describe : describe.skip;

interface TestOrganization {
  id: string;
  slug: string;
}

describeIntegration('TenantPrismaService PostgreSQL integration', () => {
  let prisma: PrismaService | undefined;
  let tenantContext: TenantContextService;
  let tenantPrisma: TenantPrismaService;
  let organizationA: TestOrganization;
  let organizationB: TestOrganization;
  const organizationIds: string[] = [];
  const tenantIds: string[] = [];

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

    const suffix = randomUUID();
    organizationA = {
      id: `test-org-a-${suffix}`,
      slug: `tenant-scope-a-${suffix}`,
    };
    organizationIds.push(organizationA.id);
    organizationA = await prisma.organization.create({
      data: {
        id: organizationA.id,
        name: `Tenant scope A ${suffix}`,
        slug: organizationA.slug,
      },
      select: { id: true, slug: true },
    });
    organizationB = {
      id: `test-org-b-${suffix}`,
      slug: `tenant-scope-b-${suffix}`,
    };
    organizationIds.push(organizationB.id);
    organizationB = await prisma.organization.create({
      data: {
        id: organizationB.id,
        name: `Tenant scope B ${suffix}`,
        slug: organizationB.slug,
      },
      select: { id: true, slug: true },
    });

    const tenantAId = `test-tenant-a-${suffix}`;
    tenantIds.push(tenantAId);
    await prisma.tenant.create({
      data: {
        id: tenantAId,
        organizationId: organizationA.id,
        firstName: 'Tenant',
        lastName: 'A',
      },
    });
    const tenantBId = `test-tenant-b-${suffix}`;
    tenantIds.push(tenantBId);
    await prisma.tenant.create({
      data: {
        id: tenantBId,
        organizationId: organizationB.id,
        firstName: 'Tenant',
        lastName: 'B',
      },
    });

    tenantContext = new TenantContextService();
    tenantPrisma = new TenantPrismaService(prisma, tenantContext);
  });

  afterAll(async () => {
    if (!prisma) return;
    try {
      if (tenantIds.length > 0) {
        await prisma.tenant.deleteMany({
          where: { id: { in: tenantIds } },
        });
      }
      if (organizationIds.length > 0) {
        await prisma.organization.deleteMany({
          where: { id: { in: organizationIds } },
        });
      }
    } finally {
      await prisma.$disconnect();
    }
  });

  it('does not return another organization tenant, even when its ID and org ID are requested', async () => {
    const context = {
      userId: 'integration-user-a',
      membershipId: 'integration-membership-a',
      roleId: 'integration-role-a',
      organizationId: organizationA.id,
      roleKey: 'owner_admin',
      propertyIds: [],
    };

    const visibleTenants = await tenantContext.run(context, async () =>
      await tenantPrisma.client.tenant.findMany({
        where: { id: { in: tenantIds } },
        select: { id: true, organizationId: true },
      }),
    );
    expect(visibleTenants).toEqual([
      { id: tenantIds[0], organizationId: organizationA.id },
    ]);

    const spoofedOrganizationQuery = await tenantContext.run(context, async () =>
      await tenantPrisma.client.tenant.findMany({
        where: { id: tenantIds[1], organizationId: organizationB.id },
      }),
    );
    expect(spoofedOrganizationQuery).toEqual([]);
  });

  it('overrides a client-supplied organization ID on create', async () => {
    const context = {
      userId: 'integration-user-a',
      membershipId: 'integration-membership-a',
      roleId: 'integration-role-a',
      organizationId: organizationA.id,
      roleKey: 'owner_admin',
      propertyIds: [],
    };

    const createdTenantId = `test-tenant-created-${randomUUID()}`;
    tenantIds.push(createdTenantId);
    const created = await tenantContext.run(context, async () =>
      await tenantPrisma.client.tenant.create({
        data: {
          id: createdTenantId,
          organizationId: organizationB.id,
          firstName: 'Created',
          lastName: 'In A',
        },
        select: { id: true, organizationId: true },
      }),
    );
    expect(created.id).toBe(createdTenantId);
    expect(created.organizationId).toBe(organizationA.id);
  });
});
