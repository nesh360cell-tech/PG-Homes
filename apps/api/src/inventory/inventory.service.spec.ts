import "reflect-metadata";
import { AllocationStatus } from "../prisma/generated-prisma";
import { TenantContextService } from "../tenant/tenant-context.service";
import { TenantPrismaService } from "../tenant/tenant-prisma.service";
import { PrismaService } from "../prisma/prisma.service";
import { AvailableBedsQueryDto } from "./dto/bed.dto";
import { PropertyQueryDto } from "./dto/property.dto";
import { InventoryService } from "./inventory.service";

describe("InventoryService", () => {
  const tenant = {
    userId: "user-a",
    membershipId: "membership-a",
    roleId: "role-a",
    organizationId: "org-a",
    roleKey: "manager",
    propertyIds: ["property-a"],
  };
  const owner = {
    ...tenant,
    roleKey: "owner_admin",
    propertyIds: [],
  };

  it("returns 404 when an ID is not visible in the tenant scope", async () => {
    const service = new InventoryService(
      {
        client: {
          property: { findFirst: jest.fn().mockResolvedValue(null) },
        },
      } as unknown as TenantPrismaService,
      { current: () => tenant } as unknown as TenantContextService,
      {} as PrismaService,
    );

    await expect(
      service.getProperty("property-from-another-org"),
    ).rejects.toMatchObject({ status: 404 });
  });

  it("returns property inventory totals scoped to the tenant", async () => {
    const propertyFindMany = jest.fn().mockResolvedValue([
      {
        id: "property-a",
        name: "Oak Tree Homes",
        isActive: true,
        buildings: [
          {
            floors: [
              {
                rooms: [
                  {
                    beds: [
                      { allocations: [{ id: "allocation-a" }] },
                      { allocations: [] },
                    ],
                  },
                  { beds: [{ allocations: [] }] },
                ],
              },
            ],
          },
        ],
      },
    ]);
    const propertyCount = jest.fn().mockResolvedValue(1);
    const service = new InventoryService(
      {
        client: {
          property: { findMany: propertyFindMany, count: propertyCount },
        },
      } as unknown as TenantPrismaService,
      { current: () => tenant } as unknown as TenantContextService,
      {} as PrismaService,
    );

    await expect(
      service.listProperties(
        Object.assign(new PropertyQueryDto(), { page: 1, limit: 20 }),
      ),
    ).resolves.toMatchObject({
      data: [
        {
          id: "property-a",
          floorCount: 1,
          roomCount: 2,
          bedCount: 3,
          occupiedBedCount: 1,
          availableBedCount: 2,
        },
      ],
      total: 1,
    });
    expect(propertyFindMany).toHaveBeenCalledWith(
      expect.objectContaining({
        where: { id: { in: ["property-a"] } },
        include: expect.objectContaining({
          buildings: {
            select: {
              floors: {
                select: {
                  rooms: {
                    select: {
                      beds: {
                        select: {
                          allocations: expect.objectContaining({
                            where: expect.objectContaining({
                              organizationId: "org-a",
                              status: AllocationStatus.ACTIVE,
                            }),
                          }),
                        },
                      },
                    },
                  },
                },
              },
            },
          },
        }),
      }),
    );
  });

  it("returns only beds without a current active allocation in the selected property", async () => {
    const findManyBeds = jest
      .fn()
      .mockResolvedValueOnce([{ id: "bed-occupied" }, { id: "bed-free" }])
      .mockResolvedValueOnce([{ id: "bed-free", name: "Bed 2" }]);
    const findManyAllocations = jest
      .fn()
      .mockResolvedValue([{ bedId: "bed-occupied" }]);
    const service = new InventoryService(
      {
        client: {
          property: {
            findFirst: jest.fn().mockResolvedValue({
              id: "property-a",
              isActive: true,
            }),
          },
          room: {
            findMany: jest.fn().mockResolvedValue([{ id: "room-a" }]),
          },
          bed: { findMany: findManyBeds },
          allocation: { findMany: findManyAllocations },
        },
      } as unknown as TenantPrismaService,
      { current: () => tenant } as unknown as TenantContextService,
      {} as PrismaService,
    );
    const query = Object.assign(new AvailableBedsQueryDto(), {
      propertyId: "property-a",
      page: 1,
      limit: 10,
    });

    await expect(service.listAvailableBeds(query)).resolves.toMatchObject({
      data: [{ id: "bed-free", name: "Bed 2" }],
      page: 1,
      limit: 10,
      total: 1,
      totalPages: 1,
    });
    expect(findManyAllocations).toHaveBeenCalledWith(
      expect.objectContaining({
        where: expect.objectContaining({
          status: AllocationStatus.ACTIVE,
          bedId: { in: ["bed-occupied", "bed-free"] },
        }),
      }),
    );
    expect(findManyBeds).toHaveBeenLastCalledWith(
      expect.objectContaining({
        where: { id: { in: ["bed-free"] } },
      }),
    );
  });

  it("returns property-scoped floors with rooms and vacant-bed counts", async () => {
    const findManyFloors = jest.fn().mockResolvedValue([
      {
        id: "floor-a",
        name: "Floor 1",
        level: 1,
        building: { id: "building-a", name: "Main Building" },
        rooms: [
          {
            id: "room-a",
            name: "101",
            capacity: 3,
            beds: [{ id: "bed-free", name: "Bed 2", allocations: [] }],
          },
        ],
      },
    ]);
    const service = new InventoryService(
      {
        client: {
          property: {
            findFirst: jest.fn().mockResolvedValue({
              id: "property-a",
              isActive: true,
            }),
          },
          floor: { findMany: findManyFloors },
        },
      } as unknown as TenantPrismaService,
      { current: () => tenant } as unknown as TenantContextService,
      {} as PrismaService,
    );

    await expect(service.listEmptyBeds("property-a")).resolves.toEqual({
      data: [
        {
          id: "floor-a",
          name: "Floor 1",
          level: 1,
          building: { id: "building-a", name: "Main Building" },
          vacantBedCount: 1,
          totalBedCount: 1,
          occupiedBedCount: 0,
          reservedBedCount: 0,
          rooms: [
            {
              id: "room-a",
              name: "101",
              capacity: 3,
              vacantBedCount: 1,
              totalBedCount: 1,
              occupiedBedCount: 0,
              reservedBedCount: 0,
              beds: [{ id: "bed-free", name: "Bed 2", status: "VACANT" }],
              vacantBeds: [{ id: "bed-free", name: "Bed 2" }],
            },
          ],
        },
      ],
    });
    expect(findManyFloors).toHaveBeenCalledWith(
      expect.objectContaining({
        where: expect.objectContaining({
          organizationId: "org-a",
          building: {
            is: expect.objectContaining({
              organizationId: "org-a",
              propertyId: "property-a",
            }),
          },
        }),
        include: expect.objectContaining({
          rooms: expect.objectContaining({
            include: expect.objectContaining({
              beds: expect.objectContaining({
                where: expect.objectContaining({
                  isActive: true,
                }),
                include: expect.objectContaining({
                  allocations: expect.objectContaining({
                    where: expect.objectContaining({
                      organizationId: "org-a",
                      status: AllocationStatus.ACTIVE,
                      OR: [{ endedAt: null }, { endedAt: expect.anything() }],
                    }),
                  }),
                }),
              }),
            }),
          }),
        }),
      }),
    );
  });

  it("classifies current, future, and unallocated beds separately", async () => {
    const now = new Date();
    const future = new Date(now.getTime() + 24 * 60 * 60 * 1000);
    const findManyFloors = jest.fn().mockResolvedValue([
      {
        id: "floor-a",
        name: "Floor 1",
        level: 1,
        building: { id: "building-a", name: "Main Building" },
        rooms: [
          {
            id: "room-a",
            name: "101",
            capacity: 3,
            beds: [
              {
                id: "occupied-bed",
                name: "Bed 1",
                allocations: [
                  { startedAt: new Date(now.getTime() - 1000), endedAt: null },
                ],
              },
              {
                id: "reserved-bed",
                name: "Bed 2",
                allocations: [{ startedAt: future, endedAt: null }],
              },
              { id: "vacant-bed", name: "Bed 3", allocations: [] },
            ],
          },
        ],
      },
    ]);
    const service = new InventoryService(
      {
        client: {
          property: {
            findFirst: jest.fn().mockResolvedValue({
              id: "property-a",
              isActive: true,
            }),
          },
          floor: { findMany: findManyFloors },
        },
      } as unknown as TenantPrismaService,
      { current: () => tenant } as unknown as TenantContextService,
      {} as PrismaService,
    );

    await expect(service.listEmptyBeds("property-a")).resolves.toMatchObject({
      data: [
        {
          totalBedCount: 3,
          occupiedBedCount: 1,
          reservedBedCount: 1,
          vacantBedCount: 1,
          rooms: [
            {
              beds: [
                { id: "occupied-bed", status: "OCCUPIED" },
                { id: "reserved-bed", status: "RESERVED" },
                { id: "vacant-bed", status: "VACANT" },
              ],
              vacantBeds: [{ id: "vacant-bed", name: "Bed 3" }],
            },
          ],
        },
      ],
    });
  });

  it("filters empty-bed rooms by share size while retaining occupied-only rooms", async () => {
    const findManyFloors = jest.fn().mockResolvedValue([
      {
        id: "floor-with-vacancies",
        name: "Floor 1",
        level: 1,
        building: { id: "building-a", name: "Main Building" },
        rooms: [
          {
            id: "room-a",
            name: "101",
            capacity: 3,
            beds: [{ id: "bed-free", name: "Bed 2", allocations: [] }],
          },
        ],
      },
      {
        id: "floor-without-vacancies",
        name: "Floor 2",
        level: 2,
        building: { id: "building-a", name: "Main Building" },
        rooms: [
          {
            id: "room-b",
            name: "201",
            capacity: 3,
            beds: [],
          },
        ],
      },
    ]);
    const service = new InventoryService(
      {
        client: {
          property: {
            findFirst: jest.fn().mockResolvedValue({
              id: "property-a",
              isActive: true,
            }),
          },
          floor: { findMany: findManyFloors },
        },
      } as unknown as TenantPrismaService,
      { current: () => tenant } as unknown as TenantContextService,
      {} as PrismaService,
    );

    await expect(service.listEmptyBeds("property-a", 3)).resolves.toMatchObject(
      {
        data: [
          { id: "floor-with-vacancies" },
          { id: "floor-without-vacancies" },
        ],
      },
    );
    expect(findManyFloors).toHaveBeenCalledWith(
      expect.objectContaining({
        include: expect.objectContaining({
          rooms: expect.objectContaining({
            where: expect.objectContaining({
              capacity: 3,
            }),
          }),
        }),
      }),
    );
  });

  it("returns 404 for a property outside the manager assignment", async () => {
    const findFirstProperty = jest.fn();
    const service = new InventoryService(
      {
        client: {
          property: { findFirst: findFirstProperty },
          floor: { findMany: jest.fn() },
        },
      } as unknown as TenantPrismaService,
      {
        current: () => ({ ...tenant, propertyIds: [] }),
      } as unknown as TenantContextService,
      {} as PrismaService,
    );

    await expect(
      service.listEmptyBeds("unassigned-property"),
    ).rejects.toMatchObject({
      status: 404,
    });
    expect(findFirstProperty).not.toHaveBeenCalled();
  });

  it("audits and deletes an empty property in the tenant organization", async () => {
    const property = {
      id: "property-a",
      name: "Empty Property",
      _count: {
        buildings: 0,
        assignments: 0,
        tenants: 0,
        leads: 0,
        bookings: 0,
        complaints: 0,
        visitors: 0,
        notices: 0,
        expenses: 0,
        auditEvents: 0,
        intakeRequests: 0,
        reportRuns: 0,
        links: 0,
        changeRequests: 0,
      },
    };
    const findFirst = jest.fn().mockResolvedValue(property);
    const auditCreate = jest.fn().mockResolvedValue({});
    const deleteMany = jest.fn().mockResolvedValue({ count: 1 });
    const pendingRequest = {
      id: "request-pending",
      entityType: "ROOM",
      entityId: "room-a",
    };
    const changeRequestFindMany = jest
      .fn()
      .mockResolvedValue([pendingRequest]);
    const changeRequestUpdateMany = jest
      .fn()
      .mockResolvedValue({ count: 1 });
    const transaction = {
      property: { findFirst, deleteMany },
      changeRequest: {
        findMany: changeRequestFindMany,
        updateMany: changeRequestUpdateMany,
      },
      auditEvent: { create: auditCreate },
    };
    const prisma = {
      $transaction: jest.fn(
        (operation: (tx: typeof transaction) => Promise<unknown>) =>
          operation(transaction),
      ),
    };
    const service = new InventoryService(
      {} as TenantPrismaService,
      { current: () => owner } as unknown as TenantContextService,
      prisma as unknown as PrismaService,
    );

    await expect(
      service.deleteEmptyProperty(
        "property-a",
        "Property was never used",
        "user-a",
      ),
    ).resolves.toEqual({ id: "property-a", deleted: true });
    expect(findFirst).toHaveBeenCalledWith(
      expect.objectContaining({
        where: { id: "property-a", organizationId: "org-a" },
      }),
    );
    expect(auditCreate).toHaveBeenCalledWith(
      expect.objectContaining({
        data: expect.objectContaining({
          organizationId: "org-a",
          action: "property.deleted",
          entityId: "property-a",
          reason: "Property was never used",
          metadata: {
            propertyName: "Empty Property",
            cancelledRequestCount: 1,
          },
        }),
      }),
    );
    expect(changeRequestFindMany).toHaveBeenCalledWith({
      where: {
        organizationId: "org-a",
        propertyId: "property-a",
        status: "PENDING",
      },
      select: { id: true, entityType: true, entityId: true },
    });
    expect(changeRequestUpdateMany).toHaveBeenCalledWith({
      where: {
        organizationId: "org-a",
        propertyId: "property-a",
        status: "PENDING",
      },
      data: expect.objectContaining({
        status: "CANCELLED",
        reviewedBy: "user-a",
        rejectionReason: expect.stringContaining("deleted"),
      }),
    });
    expect(auditCreate).toHaveBeenCalledWith(
      expect.objectContaining({
        data: expect.objectContaining({
          organizationId: "org-a",
          propertyId: null,
          actorUserId: "user-a",
          action: "inventory.change_request.cancelled",
          entityId: "room-a",
        }),
      }),
    );
    expect(deleteMany).toHaveBeenCalledWith({
      where: { id: "property-a", organizationId: "org-a" },
    });
  });

  it("refuses to delete a property with report history", async () => {
    const service = new InventoryService(
      {} as TenantPrismaService,
      { current: () => owner } as unknown as TenantContextService,
      {
        $transaction: jest.fn((operation) =>
          operation({
            property: {
              findFirst: jest.fn().mockResolvedValue({
                id: "property-a",
                name: "Used Property",
                _count: {
                  buildings: 0,
                  assignments: 0,
                  tenants: 0,
                  leads: 0,
                  bookings: 0,
                  complaints: 0,
                  visitors: 0,
                  notices: 0,
                  expenses: 0,
                  auditEvents: 0,
                  intakeRequests: 0,
                  reportRuns: 1,
                  links: 0,
                  changeRequests: 0,
                },
              }),
            },
          }),
        ),
      } as unknown as PrismaService,
    );

    await expect(
      service.deleteEmptyProperty("property-a", "No longer needed", "user-a"),
    ).rejects.toMatchObject({ status: 409 });
  });

  it("refuses to delete a property with saved links", async () => {
    const service = new InventoryService(
      {} as TenantPrismaService,
      { current: () => owner } as unknown as TenantContextService,
      {
        $transaction: jest.fn((operation) =>
          operation({
            property: {
              findFirst: jest.fn().mockResolvedValue({
                id: "property-a",
                name: "Linked Property",
                _count: {
                  buildings: 0,
                  assignments: 0,
                  tenants: 0,
                  leads: 0,
                  bookings: 0,
                  complaints: 0,
                  visitors: 0,
                  notices: 0,
                  expenses: 0,
                  auditEvents: 0,
                  intakeRequests: 0,
                  reportRuns: 0,
                  links: 1,
                  changeRequests: 0,
                },
              }),
            },
          }),
        ),
      } as unknown as PrismaService,
    );

    await expect(
      service.deleteEmptyProperty("property-a", "No longer needed", "user-a"),
    ).rejects.toMatchObject({ status: 409 });
  });
});
