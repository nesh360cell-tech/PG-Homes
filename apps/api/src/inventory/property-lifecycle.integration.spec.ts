import 'reflect-metadata';
import { randomUUID } from 'node:crypto';
import {
  ChangeRequestAction,
  ChangeRequestEntityType,
  ChangeRequestStatus,
  PropertyType,
} from '../prisma/generated-prisma';
import { PrismaService } from '../prisma/prisma.service';
import { TenantContextService, TenantContextValue } from '../tenant/tenant-context.service';
import { TenantPrismaService } from '../tenant/tenant-prisma.service';
import { AvailableBedsQueryDto } from './dto/bed.dto';
import { CreateChangeRequestDto, ChangeRequestQueryDto } from './dto/change-request.dto';
import { CreatePropertyDto, PropertyQueryDto } from './dto/property.dto';
import { InventoryService } from './inventory.service';
import { ChangeRequestService } from './change-request.service';

const testDatabaseUrl = process.env.TEST_DATABASE_URL;
const describeIntegration = testDatabaseUrl ? describe : describe.skip;

describeIntegration('owner-created property lifecycle PostgreSQL integration', () => {
  let prisma: PrismaService | undefined;
  let tenantContext: TenantContextService | undefined;
  let inventory: InventoryService | undefined;
  let changeRequests: ChangeRequestService | undefined;
  let organizationAId = '';
  let organizationBId = '';
  let ownerAId = '';
  let ownerBId = '';
  let ownerA: TenantContextValue | undefined;
  let ownerB: TenantContextValue | undefined;

  beforeAll(async () => {
    if (!testDatabaseUrl) {
      throw new Error('TEST_DATABASE_URL is required for this integration suite');
    }
    const databaseName = decodeURIComponent(
      new URL(testDatabaseUrl).pathname.replace(/^\/+/, ''),
    );
    if (!/(^|[_-])test($|[_-])/i.test(databaseName)) {
      throw new Error(
        'TEST_DATABASE_URL must point to a dedicated PostgreSQL test database',
      );
    }

    process.env.DATABASE_URL = testDatabaseUrl;
    prisma = new PrismaService();
    await prisma.$connect();
    const suffix = randomUUID();
    const organizationA = await prisma.organization.create({
      data: {
        name: `Property lifecycle A ${suffix}`,
        slug: `property-lifecycle-a-${suffix}`,
      },
      select: { id: true },
    });
    organizationAId = organizationA.id;
    const organizationB = await prisma.organization.create({
      data: {
        name: `Property lifecycle B ${suffix}`,
        slug: `property-lifecycle-b-${suffix}`,
      },
      select: { id: true },
    });
    organizationBId = organizationB.id;

    const ownerARecord = await prisma.user.create({
      data: {
        email: `property-owner-a-${suffix}@example.test`,
        passwordHash: 'integration-test-hash',
        name: 'Property Owner A',
      },
      select: { id: true },
    });
    ownerAId = ownerARecord.id;
    const ownerBRecord = await prisma.user.create({
      data: {
        email: `property-owner-b-${suffix}@example.test`,
        passwordHash: 'integration-test-hash',
        name: 'Property Owner B',
      },
      select: { id: true },
    });
    ownerBId = ownerBRecord.id;

    ownerA = {
      userId: ownerAId,
      membershipId: `property-lifecycle-membership-a-${suffix}`,
      roleId: `property-lifecycle-role-a-${suffix}`,
      organizationId: organizationAId,
      roleKey: 'owner_admin',
      propertyIds: [],
    };
    ownerB = {
      userId: ownerBId,
      membershipId: `property-lifecycle-membership-b-${suffix}`,
      roleId: `property-lifecycle-role-b-${suffix}`,
      organizationId: organizationBId,
      roleKey: 'owner_admin',
      propertyIds: [],
    };

    tenantContext = new TenantContextService();
    const tenantPrisma = new TenantPrismaService(prisma, tenantContext);
    inventory = new InventoryService(tenantPrisma, tenantContext, prisma);
    changeRequests = new ChangeRequestService(prisma, tenantContext);
  });

  afterAll(async () => {
    if (!prisma) return;
    try {
      const organizationIds = [organizationAId, organizationBId].filter(
        (id): id is string => Boolean(id),
      );
      if (organizationIds.length > 0) {
        await prisma.$transaction(async (transaction) => {
          await transaction.changeRequest.deleteMany({
            where: { organizationId: { in: organizationIds } },
          });
          await transaction.auditEvent.deleteMany({
            where: { organizationId: { in: organizationIds } },
          });
          await transaction.bed.deleteMany({
            where: { organizationId: { in: organizationIds } },
          });
          await transaction.room.deleteMany({
            where: { organizationId: { in: organizationIds } },
          });
          await transaction.floor.deleteMany({
            where: { organizationId: { in: organizationIds } },
          });
          await transaction.building.deleteMany({
            where: { organizationId: { in: organizationIds } },
          });
          await transaction.property.deleteMany({
            where: { organizationId: { in: organizationIds } },
          });
          if (ownerAId || ownerBId) {
            await transaction.user.deleteMany({
              where: {
                id: { in: [ownerAId, ownerBId].filter(Boolean) },
              },
            });
          }
          await transaction.organization.deleteMany({
            where: { id: { in: organizationIds } },
          });
        });
      }
    } finally {
      await prisma.$disconnect();
    }
  });

  it('creates inventory under new property IDs and preserves safe request history', async () => {
    const result = await tenantContext!.run(ownerA!, async () => {
      const property = await inventory!.createProperty(
        Object.assign(new CreatePropertyDto(), {
          name: 'Owner-created PG',
          address: 'Chennai',
          type: PropertyType.WOMENS_PG,
        }),
      );
      const building = await inventory!.createBuilding(property.id, {
        name: 'Main Building',
      });
      const floor = await inventory!.createFloor(property.id, building.id, {
        name: 'First Floor',
        level: 1,
      });
      const room = await inventory!.createRoom(
        property.id,
        building.id,
        floor.id,
        { name: '101', capacity: 1, amenities: [] },
      );
      const bed = await inventory!.createBed(
        property.id,
        building.id,
        floor.id,
        room.id,
        {
          name: 'Bed 1',
          monthlyRentPaise: '650000',
          depositAmountPaise: '500000',
        },
      );

      const properties = await inventory!.listProperties(
        Object.assign(new PropertyQueryDto(), { page: 1, limit: 20 }),
      );
      expect(properties.data).toEqual(
        expect.arrayContaining([
          expect.objectContaining({
            id: property.id,
            floorCount: 1,
            roomCount: 1,
            bedCount: 1,
            availableBedCount: 1,
          }),
        ]),
      );

      const availableBeds = await inventory!.listAvailableBeds(
        Object.assign(new AvailableBedsQueryDto(), {
          propertyId: property.id,
          page: 1,
          limit: 20,
        }),
      );
      expect(availableBeds.data).toEqual(
        expect.arrayContaining([expect.objectContaining({ id: bed.id })]),
      );

      const approvedRequest = await changeRequests!.create(
        Object.assign(new CreateChangeRequestDto(), {
          propertyId: property.id,
          entityType: ChangeRequestEntityType.BED,
          entityId: bed.id,
          action: ChangeRequestAction.MODIFY,
          proposedValues: { name: 'Bed 1A' },
          reason: 'Correct bed label',
        }),
        ownerAId,
      );
      await changeRequests!.approve(
        approvedRequest.id,
        'Approved bed label',
        ownerAId,
      );

      const rejectedRequest = await changeRequests!.create(
        Object.assign(new CreateChangeRequestDto(), {
          propertyId: property.id,
          entityType: ChangeRequestEntityType.ROOM,
          entityId: room.id,
          action: ChangeRequestAction.MODIFY,
          proposedValues: { name: 'Rejected Room Name' },
          reason: 'Propose a room name',
        }),
        ownerAId,
      );
      await changeRequests!.reject(
        rejectedRequest.id,
        'Keep the existing room name',
        ownerAId,
      );

      await expect(
        inventory!.deleteEmptyProperty(
          property.id,
          'Property has inventory and request history',
          ownerAId,
        ),
      ).rejects.toMatchObject({ status: 409 });

      const otherOwnerProperty = await tenantContext!.run(ownerB!, () =>
        inventory!.createProperty(
          Object.assign(new CreatePropertyDto(), {
            name: 'Other Owner PG',
          }),
        ),
      );
      await expect(
        changeRequests!.create(
          Object.assign(new CreateChangeRequestDto(), {
            propertyId: otherOwnerProperty.id,
            entityType: ChangeRequestEntityType.PROPERTY,
            entityId: otherOwnerProperty.id,
            action: ChangeRequestAction.MODIFY,
            proposedValues: { name: 'Unauthorized edit' },
            reason: 'Must not cross organizations',
          }),
          ownerAId,
        ),
      ).rejects.toMatchObject({ status: 404 });
      await expect(
        inventory!.deleteEmptyProperty(
          otherOwnerProperty.id,
          'Must not cross organizations',
          ownerAId,
        ),
      ).rejects.toMatchObject({ status: 404 });

      return {
        propertyId: property.id,
        bedId: bed.id,
        roomId: room.id,
        approvedRequestId: approvedRequest.id,
        rejectedRequestId: rejectedRequest.id,
      };
    });

    const bed = await prisma!.bed.findFirstOrThrow({
      where: { id: result.bedId, organizationId: organizationAId },
    });
    const room = await prisma!.room.findFirstOrThrow({
      where: { id: result.roomId, organizationId: organizationAId },
    });
    expect(bed.name).toBe('Bed 1A');
    expect(room.name).toBe('101');
    const historicalRequests = await prisma!.changeRequest.findMany({
      where: {
        organizationId: organizationAId,
        id: { in: [result.approvedRequestId, result.rejectedRequestId] },
      },
      orderBy: { createdAt: 'asc' },
    });
    expect(
      historicalRequests.find(
        (request) => request.id === result.approvedRequestId,
      )?.status,
    ).toBe(ChangeRequestStatus.APPROVED);
    expect(
      historicalRequests.find(
        (request) => request.id === result.rejectedRequestId,
      )?.status,
    ).toBe(ChangeRequestStatus.REJECTED);
  });

  it('cancels pending requests and retains their records when an empty property is deleted', async () => {
    const result = await tenantContext!.run(ownerA!, async () => {
      const property = await inventory!.createProperty(
        Object.assign(new CreatePropertyDto(), {
          name: 'Empty Owner-created PG',
        }),
      );
      const pendingModify = await changeRequests!.create(
        Object.assign(new CreateChangeRequestDto(), {
          propertyId: property.id,
          entityType: ChangeRequestEntityType.PROPERTY,
          entityId: property.id,
          action: ChangeRequestAction.MODIFY,
          proposedValues: { name: 'Pending Rename' },
          reason: 'Rename before deletion',
        }),
        ownerAId,
      );
      const deletionRequest = await changeRequests!.create(
        Object.assign(new CreateChangeRequestDto(), {
          propertyId: property.id,
          entityType: ChangeRequestEntityType.PROPERTY,
          entityId: property.id,
          action: ChangeRequestAction.DELETE,
          reason: 'Unused test property',
        }),
        ownerAId,
      );
      await changeRequests!.approve(
        deletionRequest.id,
        'Approve safe deletion',
        ownerAId,
      );

      const rows = await prisma!.changeRequest.findMany({
        where: {
          organizationId: organizationAId,
          id: { in: [pendingModify.id, deletionRequest.id] },
        },
        orderBy: { id: 'asc' },
      });
      expect(rows.find((row) => row.id === pendingModify.id)).toMatchObject({
        status: ChangeRequestStatus.CANCELLED,
        propertyId: null,
        reason: 'Rename before deletion',
        rejectionReason:
          'Property was deleted before this request could be reviewed',
      });
      expect(rows.find((row) => row.id === deletionRequest.id)).toMatchObject({
        status: ChangeRequestStatus.APPROVED,
        propertyId: null,
      });

      const summary = await changeRequests!.summary();
      expect(summary.cancelled).toBeGreaterThanOrEqual(1);
      expect(summary.approved).toBeGreaterThanOrEqual(1);
      const page = await changeRequests!.list(
        Object.assign(new ChangeRequestQueryDto(), { page: 1, limit: 100 }),
      );
      expect(page.data).toEqual(
        expect.arrayContaining([
          expect.objectContaining({
            id: pendingModify.id,
            property: null,
            status: ChangeRequestStatus.CANCELLED,
          }),
          expect.objectContaining({
            id: deletionRequest.id,
            property: null,
            status: ChangeRequestStatus.APPROVED,
          }),
        ]),
      );

      return property.id;
    });

    await expect(
      prisma!.property.findFirst({
        where: { id: result, organizationId: organizationAId },
      }),
    ).resolves.toBeNull();
    const cancellationAudit = await prisma!.auditEvent.findFirst({
      where: {
        organizationId: organizationAId,
        action: 'inventory.change_request.cancelled',
        entityId: result,
      },
    });
    expect(cancellationAudit).toBeTruthy();
  });
});
