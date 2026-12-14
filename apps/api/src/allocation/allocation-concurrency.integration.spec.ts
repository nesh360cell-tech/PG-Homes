import 'reflect-metadata';
import { randomUUID } from 'node:crypto';
import { AllocationService } from './allocation.service';
import { PrismaService } from '../prisma/prisma.service';
import { TenantContextService } from '../tenant/tenant-context.service';
import { PolicyService } from '../authorization/policy.service';

const testDatabaseUrl = process.env.TEST_DATABASE_URL;
const describeIntegration = testDatabaseUrl ? describe : describe.skip;

describeIntegration('Allocation concurrency PostgreSQL integration', () => {
  let prisma: PrismaService | undefined;
  let service: AllocationService;
  let contextService: TenantContextService;
  const organizationIds: string[] = [];
  const propertyIds: string[] = [];
  const buildingIds: string[] = [];
  const floorIds: string[] = [];
  const roomIds: string[] = [];
  const bedIds: string[] = [];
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
    const organization = await prisma.organization.create({
      data: {
        name: `Allocation concurrency ${suffix}`,
        slug: `allocation-concurrency-${suffix}`,
      },
      select: { id: true },
    });
    organizationIds.push(organization.id);
    const property = await prisma.property.create({
      data: {
        organizationId: organization.id,
        name: `Concurrency property ${suffix}`,
      },
      select: { id: true },
    });
    propertyIds.push(property.id);
    const building = await prisma.building.create({
      data: {
        organizationId: organization.id,
        propertyId: property.id,
        name: `Building ${suffix}`,
      },
      select: { id: true },
    });
    buildingIds.push(building.id);
    const floor = await prisma.floor.create({
      data: {
        organizationId: organization.id,
        buildingId: building.id,
        name: `Floor ${suffix}`,
      },
      select: { id: true },
    });
    floorIds.push(floor.id);
    const room = await prisma.room.create({
      data: {
        organizationId: organization.id,
        floorId: floor.id,
        name: `Room ${suffix}`,
        capacity: 2,
      },
      select: { id: true },
    });
    roomIds.push(room.id);
    const bed = await prisma.bed.create({
      data: {
        organizationId: organization.id,
        roomId: room.id,
        name: `Bed ${suffix}`,
        monthlyRentPaise: 100000n,
        depositAmountPaise: 50000n,
      },
      select: { id: true },
    });
    bedIds.push(bed.id);

    for (const name of ['One', 'Two']) {
      const tenant = await prisma.tenant.create({
        data: {
          organizationId: organization.id,
          propertyId: property.id,
          firstName: 'Concurrency',
          lastName: name,
        },
        select: { id: true },
      });
      tenantIds.push(tenant.id);
    }

    contextService = new TenantContextService();
    service = new AllocationService(
      prisma,
      contextService,
      { can: jest.fn().mockResolvedValue(true) } as unknown as PolicyService,
      {
        createAllocationInvoices: jest.fn().mockResolvedValue(undefined),
      } as never,
    );
  });

  afterAll(async () => {
    if (!prisma) return;
    try {
      if (organizationIds.length > 0) {
        await prisma.allocation.deleteMany({
          where: { organizationId: { in: organizationIds } },
        });
        await prisma.tenant.deleteMany({
          where: { organizationId: { in: organizationIds } },
        });
        await prisma.bed.deleteMany({
          where: { id: { in: bedIds } },
        });
        await prisma.room.deleteMany({
          where: { id: { in: roomIds } },
        });
        await prisma.floor.deleteMany({
          where: { id: { in: floorIds } },
        });
        await prisma.building.deleteMany({
          where: { id: { in: buildingIds } },
        });
        await prisma.property.deleteMany({
          where: { id: { in: propertyIds } },
        });
        await prisma.organization.deleteMany({
          where: { id: { in: organizationIds } },
        });
      }
    } finally {
      await prisma.$disconnect();
    }
  });

  it('allows only one concurrent request to allocate the same bed', async () => {
    if (!prisma || tenantIds.length !== 2 || bedIds.length !== 1) {
      throw new Error('Integration fixtures were not created');
    }
    const context = {
      userId: 'allocation-integration-manager',
      membershipId: 'allocation-integration-membership',
      roleId: 'allocation-integration-role',
      organizationId: organizationIds[0],
      roleKey: 'manager',
      propertyIds: propertyIds,
    };
    const results = await contextService.run(context, () =>
      Promise.allSettled(
        tenantIds.map((tenantId) =>
          service.create(
            { tenantId, bedId: bedIds[0] },
            context.userId,
          ),
        ),
      ),
    );

    expect(results.filter((result) => result.status === 'fulfilled')).toHaveLength(1);
    const rejected = results.filter(
      (result): result is PromiseRejectedResult => result.status === 'rejected',
    );
    expect(rejected).toHaveLength(1);
    expect(rejected[0].reason).toMatchObject({
      status: 409,
      response: { code: 'ALLOCATION_CONFLICT' },
    });
    await expect(
      prisma.allocation.count({
        where: {
          organizationId: organizationIds[0],
          bedId: bedIds[0],
          status: 'ACTIVE',
        },
      }),
    ).resolves.toBe(1);
  });
});
