import { HttpStatus, Injectable } from "@nestjs/common";
import { AllocationStatus, Prisma } from "../prisma/generated-prisma";
import { AppErrorCode } from "../common/app-error-codes";
import { AppException } from "../common/app-exception";
import { Page, paginate } from "../common/pagination";
import { TenantContextService } from "../tenant/tenant-context.service";
import { TenantPrismaService } from "../tenant/tenant-prisma.service";
import { PrismaService } from "../prisma/prisma.service";
import {
  BedQueryDto,
  AvailableBedsQueryDto,
  CreateBedDto,
  UpdateBedDto,
} from "./dto/bed.dto";
import {
  BuildingQueryDto,
  CreateBuildingDto,
  UpdateBuildingDto,
} from "./dto/building.dto";
import { FloorQueryDto, CreateFloorDto, UpdateFloorDto } from "./dto/floor.dto";
import {
  PropertyQueryDto,
  CreatePropertyDto,
  UpdatePropertyDto,
} from "./dto/property.dto";
import { CreateRoomDto, RoomQueryDto, UpdateRoomDto } from "./dto/room.dto";

@Injectable()
export class InventoryService {
  constructor(
    private readonly tenantPrisma: TenantPrismaService,
    private readonly tenantContext: TenantContextService,
    private readonly prisma: PrismaService,
  ) {}

  async listProperties(query: PropertyQueryDto): Promise<Page<unknown>> {
    const tenant = this.requireTenant();
    const where = {
      ...(query.isActive === undefined ? {} : { isActive: query.isActive }),
      ...(tenant.roleKey === "owner_admin"
        ? {}
        : { id: { in: tenant.propertyIds } }),
    };
    const result = await paginate(
      query.page,
      query.limit,
      (skip, take) =>
        this.db.property.findMany({
          where,
          skip,
          take,
          orderBy: { createdAt: "desc" },
          include: {
            buildings: {
              select: {
                floors: {
                  select: {
                    rooms: {
                      select: {
                        beds: {
                          select: {
                            allocations: {
                              where: {
                                organizationId: tenant.organizationId,
                                status: AllocationStatus.ACTIVE,
                                OR: [
                                  { endedAt: null },
                                  { endedAt: { gt: new Date() } },
                                ],
                              },
                              select: { id: true },
                            },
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
      () => this.db.property.count({ where }),
    );
    return {
      ...result,
      data: result.data.map((property) => {
        const floors = property.buildings.flatMap(
          (building) => building.floors,
        );
        const rooms = floors.flatMap((floor) => floor.rooms);
        const beds = rooms.flatMap((room) => room.beds);
        const occupiedBedCount = beds.filter(
          (bed) => bed.allocations.length > 0,
        ).length;
        const { buildings, ...propertyRecord } = property;
        void buildings;
        return {
          ...propertyRecord,
          floorCount: floors.length,
          roomCount: rooms.length,
          bedCount: beds.length,
          occupiedBedCount,
          availableBedCount: beds.length - occupiedBedCount,
        };
      }),
    };
  }

  createProperty(input: CreatePropertyDto) {
    const organizationId = this.requireTenant().organizationId;
    return this.write(() =>
      this.db.property.create({
        data: {
          organizationId,
          name: input.name,
          address: input.address,
          imageUrl: input.imageUrl,
          type: input.type,
        },
      }),
    );
  }

  getProperty(propertyId: string) {
    return this.db.property
      .findFirst({ where: { id: propertyId } })
      .then((property) => {
        if (!property) throw this.notFound();
        return property;
      });
  }

  async updateProperty(propertyId: string, input: UpdatePropertyDto) {
    this.assertHasUpdate(input);
    await this.getProperty(propertyId);
    return this.write(async () => {
      const result = await this.db.property.updateMany({
        where: { id: propertyId },
        data: input,
      });
      if (result.count !== 1) throw this.notFound();
      return this.getProperty(propertyId);
    });
  }

  async deactivateProperty(propertyId: string) {
    await this.getProperty(propertyId);
    return this.write(async () => {
      const result = await this.db.property.updateMany({
        where: { id: propertyId },
        data: { isActive: false },
      });
      if (result.count !== 1) throw this.notFound();
      return { id: propertyId, isActive: false };
    });
  }

  async deleteEmptyProperty(
    propertyId: string,
    reason: string,
    actorUserId: string,
  ) {
    const tenant = this.requireTenant();
    if (tenant.userId !== actorUserId || tenant.roleKey !== "owner_admin") {
      throw this.notFound();
    }

    return this.write(() =>
      this.prisma.$transaction(async (transaction) => {
        const property = await transaction.property.findFirst({
          where: {
            id: propertyId,
            organizationId: tenant.organizationId,
          },
          select: {
            id: true,
            name: true,
            _count: {
              select: {
                buildings: true,
                assignments: true,
                tenants: true,
                leads: true,
                bookings: true,
                complaints: true,
                visitors: true,
                notices: true,
                expenses: true,
                auditEvents: true,
                intakeRequests: true,
                reportRuns: true,
                links: true,
                changeRequests: {
                  where: { status: { not: "PENDING" } },
                },
              },
            },
          },
        });
        if (!property) throw this.notFound();
        if (Object.values(property._count).some((count) => count > 0)) {
          throw new AppException(
            HttpStatus.CONFLICT,
            AppErrorCode.RESOURCE_IN_USE,
            "Only an unused property without inventory, assignments, tenant or financial records, links, report history, or audit and request history can be permanently deleted. Deactivate the property to preserve its records.",
          );
        }

        const cancellationReason =
          "Property was deleted before this request could be reviewed";
        const pendingRequests = await transaction.changeRequest.findMany({
          where: {
            organizationId: tenant.organizationId,
            propertyId,
            status: "PENDING",
          },
          select: { id: true, entityType: true, entityId: true },
        });
        if (pendingRequests.length > 0) {
          const reviewedAt = new Date();
          await transaction.changeRequest.updateMany({
            where: {
              organizationId: tenant.organizationId,
              propertyId,
              status: "PENDING",
            },
            data: {
              status: "CANCELLED",
              reviewedBy: actorUserId,
              reviewedAt,
              rejectionReason: cancellationReason,
            },
          });
          for (const pendingRequest of pendingRequests) {
            await transaction.auditEvent.create({
              data: {
                organizationId: tenant.organizationId,
                propertyId: null,
                actorUserId,
                action: "inventory.change_request.cancelled",
                entityType: pendingRequest.entityType,
                entityId: pendingRequest.entityId,
                reason: cancellationReason,
                metadata: {
                  changeRequestId: pendingRequest.id,
                  deletedEntityType: "PROPERTY",
                  deletedEntityId: propertyId,
                },
              },
            });
          }
        }

        await transaction.auditEvent.create({
          data: {
            organizationId: tenant.organizationId,
            propertyId: null,
            actorUserId,
            action: "property.deleted",
            entityType: "Property",
            entityId: property.id,
            reason: reason.trim(),
            metadata: {
              propertyName: property.name,
              cancelledRequestCount: pendingRequests.length,
            },
          },
        });
        const deleted = await transaction.property.deleteMany({
          where: {
            id: propertyId,
            organizationId: tenant.organizationId,
          },
        });
        if (deleted.count !== 1) throw this.notFound();
        return { id: propertyId, deleted: true };
      }),
    );
  }

  async listBuildings(propertyId: string, query: BuildingQueryDto) {
    await this.requireProperty(propertyId);
    const where = {
      propertyId,
      ...(query.isActive === undefined ? {} : { isActive: query.isActive }),
    };
    return paginate(
      query.page,
      query.limit,
      (skip, take) =>
        this.db.building.findMany({
          where,
          skip,
          take,
          orderBy: { name: "asc" },
        }),
      () => this.db.building.count({ where }),
    );
  }

  async createBuilding(propertyId: string, input: CreateBuildingDto) {
    await this.requireProperty(propertyId, true);
    const organizationId = this.requireTenant().organizationId;
    return this.write(() =>
      this.db.building.create({
        data: { organizationId, propertyId, name: input.name },
      }),
    );
  }

  async getBuilding(propertyId: string, buildingId: string) {
    await this.requireProperty(propertyId);
    const building = await this.db.building.findFirst({
      where: { id: buildingId, propertyId },
    });
    if (!building) throw this.notFound();
    return building;
  }

  async updateBuilding(
    propertyId: string,
    buildingId: string,
    input: UpdateBuildingDto,
  ) {
    this.assertHasUpdate(input);
    await this.getBuilding(propertyId, buildingId);
    if (input.isActive === true) await this.requireProperty(propertyId, true);
    return this.write(async () => {
      const result = await this.db.building.updateMany({
        where: { id: buildingId, propertyId },
        data: input,
      });
      if (result.count !== 1) throw this.notFound();
      return this.getBuilding(propertyId, buildingId);
    });
  }

  async deactivateBuilding(propertyId: string, buildingId: string) {
    await this.getBuilding(propertyId, buildingId);
    return this.write(async () => {
      const result = await this.db.building.updateMany({
        where: { id: buildingId, propertyId },
        data: { isActive: false },
      });
      if (result.count !== 1) throw this.notFound();
      return { id: buildingId, isActive: false };
    });
  }

  async listFloors(
    propertyId: string,
    buildingId: string,
    query: FloorQueryDto,
  ) {
    await this.requireBuilding(propertyId, buildingId);
    const where = {
      buildingId,
      ...(query.isActive === undefined ? {} : { isActive: query.isActive }),
    };
    return paginate(
      query.page,
      query.limit,
      (skip, take) =>
        this.db.floor.findMany({
          where,
          skip,
          take,
          orderBy: [{ level: "asc" }, { name: "asc" }],
        }),
      () => this.db.floor.count({ where }),
    );
  }

  async createFloor(
    propertyId: string,
    buildingId: string,
    input: CreateFloorDto,
  ) {
    await this.requireBuilding(propertyId, buildingId, true);
    const organizationId = this.requireTenant().organizationId;
    return this.write(() =>
      this.db.floor.create({
        data: {
          organizationId,
          buildingId,
          name: input.name,
          level: input.level,
        },
      }),
    );
  }

  async getFloor(propertyId: string, buildingId: string, floorId: string) {
    await this.requireBuilding(propertyId, buildingId);
    const floor = await this.db.floor.findFirst({
      where: { id: floorId, buildingId },
    });
    if (!floor) throw this.notFound();
    return floor;
  }

  async updateFloor(
    propertyId: string,
    buildingId: string,
    floorId: string,
    input: UpdateFloorDto,
  ) {
    this.assertHasUpdate(input);
    await this.getFloor(propertyId, buildingId, floorId);
    if (input.isActive === true) {
      await this.requireBuilding(propertyId, buildingId, true);
    }
    return this.write(async () => {
      const result = await this.db.floor.updateMany({
        where: { id: floorId, buildingId },
        data: input,
      });
      if (result.count !== 1) throw this.notFound();
      return this.getFloor(propertyId, buildingId, floorId);
    });
  }

  async deactivateFloor(
    propertyId: string,
    buildingId: string,
    floorId: string,
  ) {
    await this.getFloor(propertyId, buildingId, floorId);
    return this.write(async () => {
      const result = await this.db.floor.updateMany({
        where: { id: floorId, buildingId },
        data: { isActive: false },
      });
      if (result.count !== 1) throw this.notFound();
      return { id: floorId, isActive: false };
    });
  }

  async listRooms(
    propertyId: string,
    buildingId: string,
    floorId: string,
    query: RoomQueryDto,
  ) {
    await this.requireFloor(propertyId, buildingId, floorId);
    const where = {
      floorId,
      ...(query.isActive === undefined ? {} : { isActive: query.isActive }),
    };
    return paginate(
      query.page,
      query.limit,
      (skip, take) =>
        this.db.room.findMany({
          where,
          skip,
          take,
          orderBy: { name: "asc" },
        }),
      () => this.db.room.count({ where }),
    );
  }

  async createRoom(
    propertyId: string,
    buildingId: string,
    floorId: string,
    input: CreateRoomDto,
  ) {
    await this.requireFloor(propertyId, buildingId, floorId, true);
    const organizationId = this.requireTenant().organizationId;
    return this.write(() =>
      this.db.room.create({
        data: {
          organizationId,
          floorId,
          name: input.name,
          capacity: input.capacity,
          amenities: input.amenities,
        },
      }),
    );
  }

  async getRoom(
    propertyId: string,
    buildingId: string,
    floorId: string,
    roomId: string,
  ) {
    await this.requireFloor(propertyId, buildingId, floorId);
    const room = await this.db.room.findFirst({
      where: { id: roomId, floorId },
    });
    if (!room) throw this.notFound();
    return room;
  }

  async updateRoom(
    propertyId: string,
    buildingId: string,
    floorId: string,
    roomId: string,
    input: UpdateRoomDto,
  ) {
    this.assertHasUpdate(input);
    const current = await this.getRoom(propertyId, buildingId, floorId, roomId);
    if (
      input.capacity !== undefined &&
      (await this.db.bed.count({ where: { roomId } })) > input.capacity
    ) {
      throw new AppException(
        HttpStatus.CONFLICT,
        AppErrorCode.CAPACITY_EXCEEDED,
        "Room capacity cannot be lower than its existing bed count",
      );
    }
    if (input.isActive === true) {
      await this.requireFloor(propertyId, buildingId, floorId, true);
    }
    return this.write(async () => {
      const result = await this.db.room.updateMany({
        where: { id: roomId, floorId },
        data: input,
      });
      if (result.count !== 1) throw this.notFound();
      return this.getRoom(propertyId, buildingId, floorId, roomId);
    });
  }

  async deactivateRoom(
    propertyId: string,
    buildingId: string,
    floorId: string,
    roomId: string,
  ) {
    await this.getRoom(propertyId, buildingId, floorId, roomId);
    return this.write(async () => {
      const result = await this.db.room.updateMany({
        where: { id: roomId, floorId },
        data: { isActive: false },
      });
      if (result.count !== 1) throw this.notFound();
      return { id: roomId, isActive: false };
    });
  }

  async listBeds(
    propertyId: string,
    buildingId: string,
    floorId: string,
    roomId: string,
    query: BedQueryDto,
  ) {
    await this.requireRoom(propertyId, buildingId, floorId, roomId);
    const where = {
      roomId,
      ...(query.isActive === undefined ? {} : { isActive: query.isActive }),
    };
    return paginate(
      query.page,
      query.limit,
      (skip, take) =>
        this.db.bed.findMany({
          where,
          skip,
          take,
          orderBy: { name: "asc" },
        }),
      () => this.db.bed.count({ where }),
    );
  }

  async createBed(
    propertyId: string,
    buildingId: string,
    floorId: string,
    roomId: string,
    input: CreateBedDto,
  ) {
    const room = await this.requireRoom(
      propertyId,
      buildingId,
      floorId,
      roomId,
      true,
    );
    const bedCount = await this.db.bed.count({ where: { roomId } });
    if (bedCount >= room.capacity) {
      throw new AppException(
        HttpStatus.CONFLICT,
        AppErrorCode.CAPACITY_EXCEEDED,
        "Room capacity has been reached",
      );
    }
    const organizationId = this.requireTenant().organizationId;
    return this.write(() =>
      this.db.bed.create({
        data: {
          organizationId,
          roomId,
          name: input.name,
          monthlyRentPaise: BigInt(input.monthlyRentPaise),
          depositAmountPaise: BigInt(input.depositAmountPaise),
        },
      }),
    );
  }

  async getBed(
    propertyId: string,
    buildingId: string,
    floorId: string,
    roomId: string,
    bedId: string,
  ) {
    await this.requireRoom(propertyId, buildingId, floorId, roomId);
    const bed = await this.db.bed.findFirst({
      where: { id: bedId, roomId },
    });
    if (!bed) throw this.notFound();
    return bed;
  }

  async updateBed(
    propertyId: string,
    buildingId: string,
    floorId: string,
    roomId: string,
    bedId: string,
    input: UpdateBedDto,
  ) {
    this.assertHasUpdate(input);
    await this.getBed(propertyId, buildingId, floorId, roomId, bedId);
    if (input.isActive === true) {
      await this.requireRoom(propertyId, buildingId, floorId, roomId, true);
    }
    return this.write(async () => {
      const result = await this.db.bed.updateMany({
        where: { id: bedId, roomId },
        data: {
          ...(input.name !== undefined ? { name: input.name } : {}),
          ...(input.monthlyRentPaise !== undefined
            ? { monthlyRentPaise: BigInt(input.monthlyRentPaise) }
            : {}),
          ...(input.depositAmountPaise !== undefined
            ? { depositAmountPaise: BigInt(input.depositAmountPaise) }
            : {}),
          ...(input.isActive !== undefined ? { isActive: input.isActive } : {}),
        },
      });
      if (result.count !== 1) throw this.notFound();
      return this.getBed(propertyId, buildingId, floorId, roomId, bedId);
    });
  }

  async deactivateBed(
    propertyId: string,
    buildingId: string,
    floorId: string,
    roomId: string,
    bedId: string,
  ) {
    await this.getBed(propertyId, buildingId, floorId, roomId, bedId);
    return this.write(async () => {
      const result = await this.db.bed.updateMany({
        where: { id: bedId, roomId },
        data: { isActive: false },
      });
      if (result.count !== 1) throw this.notFound();
      return { id: bedId, isActive: false };
    });
  }

  async listAvailableBeds(query: AvailableBedsQueryDto) {
    await this.requireProperty(query.propertyId, true);
    const tenant = this.requireTenant();
    const rooms = await this.db.room.findMany({
      where: {
        isActive: true,
        floor: {
          is: {
            organizationId: tenant.organizationId,
            isActive: true,
            building: {
              is: {
                organizationId: tenant.organizationId,
                propertyId: query.propertyId,
                isActive: true,
              },
            },
          },
        },
      },
      select: { id: true },
    });
    const roomIds = rooms.map(({ id }) => id);
    if (roomIds.length === 0) {
      return {
        data: [],
        page: query.page,
        limit: query.limit,
        total: 0,
        totalPages: 0,
      } satisfies Page<never>;
    }

    const candidates = await this.db.bed.findMany({
      where: { roomId: { in: roomIds }, isActive: true },
      select: { id: true },
      orderBy: { createdAt: "desc" },
    });
    const candidateIds = candidates.map(({ id }) => id);
    if (candidateIds.length === 0) {
      return {
        data: [],
        page: query.page,
        limit: query.limit,
        total: 0,
        totalPages: 0,
      } satisfies Page<never>;
    }

    const now = new Date();
    const activeAllocations = await this.db.allocation.findMany({
      where: {
        bedId: { in: candidateIds },
        status: AllocationStatus.ACTIVE,
        startedAt: { lte: now },
        OR: [{ endedAt: null }, { endedAt: { gt: now } }],
      },
      select: { bedId: true },
    });
    const occupiedIds = new Set(activeAllocations.map(({ bedId }) => bedId));
    const availableIds = candidateIds.filter((id) => !occupiedIds.has(id));
    const skip = (query.page - 1) * query.limit;
    const pageIds = availableIds.slice(skip, skip + query.limit);
    const data =
      pageIds.length === 0
        ? []
        : await this.db.bed.findMany({
            where: { id: { in: pageIds } },
            include: {
              room: {
                select: {
                  id: true,
                  name: true,
                  amenities: true,
                  floor: {
                    select: {
                      id: true,
                      name: true,
                      building: {
                        select: {
                          id: true,
                          name: true,
                          propertyId: true,
                        },
                      },
                    },
                  },
                },
              },
            },
            orderBy: { createdAt: "desc" },
          });
    return {
      data,
      page: query.page,
      limit: query.limit,
      total: availableIds.length,
      totalPages: Math.ceil(availableIds.length / query.limit),
    };
  }

  async listEmptyBeds(propertyId: string, capacity?: number) {
    const tenant = this.requireTenant();
    if (
      tenant.roleKey !== "owner_admin" &&
      !tenant.propertyIds.includes(propertyId)
    ) {
      throw this.notFound();
    }
    await this.requireProperty(propertyId, true);

    const now = new Date();
    const floors = await this.db.floor.findMany({
      where: {
        organizationId: tenant.organizationId,
        isActive: true,
        building: {
          is: {
            organizationId: tenant.organizationId,
            propertyId,
            isActive: true,
          },
        },
      },
      orderBy: [
        { building: { name: "asc" } },
        { level: "asc" },
        { name: "asc" },
      ],
      include: {
        building: { select: { id: true, name: true } },
        rooms: {
          where: {
            organizationId: tenant.organizationId,
            isActive: true,
            ...(capacity === undefined ? {} : { capacity }),
          },
          orderBy: { name: "asc" },
          include: {
            beds: {
              where: {
                organizationId: tenant.organizationId,
                isActive: true,
              },
              orderBy: { name: "asc" },
              include: {
                allocations: {
                  where: {
                    organizationId: tenant.organizationId,
                    status: AllocationStatus.ACTIVE,
                    OR: [{ endedAt: null }, { endedAt: { gt: now } }],
                  },
                  select: { startedAt: true, endedAt: true },
                },
              },
            },
          },
        },
      },
    });

    const data = floors.map((floor) => {
      const rooms = floor.rooms.map((room) => {
        const beds = room.beds.map((bed) => {
          const occupied = bed.allocations.some(
            (allocation) =>
              allocation.startedAt <= now &&
              (allocation.endedAt === null || allocation.endedAt > now),
          );
          const reserved =
            !occupied &&
            bed.allocations.some(
              (allocation) =>
                allocation.startedAt > now &&
                (allocation.endedAt === null ||
                  allocation.endedAt > allocation.startedAt),
            );
          return {
            id: bed.id,
            name: bed.name,
            status: occupied ? "OCCUPIED" : reserved ? "RESERVED" : "VACANT",
          };
        });
        const vacantBeds = beds
          .filter((bed) => bed.status === "VACANT")
          .map(({ id, name }) => ({ id, name }));
        return {
          id: room.id,
          name: room.name,
          capacity: room.capacity,
          totalBedCount: beds.length,
          occupiedBedCount: beds.filter((bed) => bed.status === "OCCUPIED")
            .length,
          reservedBedCount: beds.filter((bed) => bed.status === "RESERVED")
            .length,
          vacantBedCount: vacantBeds.length,
          beds,
          vacantBeds,
        };
      });
      return {
        id: floor.id,
        name: floor.name,
        level: floor.level,
        building: floor.building,
        totalBedCount: rooms.reduce(
          (total, room) => total + room.totalBedCount,
          0,
        ),
        occupiedBedCount: rooms.reduce(
          (total, room) => total + room.occupiedBedCount,
          0,
        ),
        reservedBedCount: rooms.reduce(
          (total, room) => total + room.reservedBedCount,
          0,
        ),
        vacantBedCount: rooms.reduce(
          (total, room) => total + room.vacantBedCount,
          0,
        ),
        rooms,
      };
    });
    return { data };
  }

  private get db() {
    return this.tenantPrisma.client;
  }

  private requireTenant() {
    const tenant = this.tenantContext.current();
    if (!tenant) {
      throw new AppException(
        HttpStatus.FORBIDDEN,
        AppErrorCode.FORBIDDEN,
        "Tenant context is required",
      );
    }
    return tenant;
  }

  private async requireProperty(propertyId: string, active = false) {
    const property = await this.db.property.findFirst({
      where: { id: propertyId, ...(active ? { isActive: true } : {}) },
      select: { id: true, isActive: true },
    });
    if (!property) throw this.notFound();
    return property;
  }

  private async requireBuilding(
    propertyId: string,
    buildingId: string,
    active = false,
  ) {
    await this.requireProperty(propertyId, active);
    const building = await this.db.building.findFirst({
      where: {
        id: buildingId,
        propertyId,
        ...(active ? { isActive: true } : {}),
      },
      select: { id: true, isActive: true },
    });
    if (!building) throw this.notFound();
    return building;
  }

  private async requireFloor(
    propertyId: string,
    buildingId: string,
    floorId: string,
    active = false,
  ) {
    await this.requireBuilding(propertyId, buildingId, active);
    const floor = await this.db.floor.findFirst({
      where: {
        id: floorId,
        buildingId,
        ...(active ? { isActive: true } : {}),
      },
      select: { id: true, isActive: true },
    });
    if (!floor) throw this.notFound();
    return floor;
  }

  private async requireRoom(
    propertyId: string,
    buildingId: string,
    floorId: string,
    roomId: string,
    active = false,
  ) {
    await this.requireFloor(propertyId, buildingId, floorId, active);
    const room = await this.db.room.findFirst({
      where: {
        id: roomId,
        floorId,
        ...(active ? { isActive: true } : {}),
      },
      select: { id: true, isActive: true, capacity: true },
    });
    if (!room) throw this.notFound();
    return room;
  }

  private assertHasUpdate(input: object): void {
    if (!Object.values(input).some((value) => value !== undefined)) {
      throw new AppException(
        HttpStatus.BAD_REQUEST,
        AppErrorCode.EMPTY_UPDATE,
        "At least one field must be provided",
      );
    }
  }

  private notFound(): AppException {
    return new AppException(
      HttpStatus.NOT_FOUND,
      AppErrorCode.NOT_FOUND,
      "Resource not found",
    );
  }

  private async write<T>(operation: () => Promise<T>): Promise<T> {
    try {
      return await operation();
    } catch (error) {
      if (error instanceof Prisma.PrismaClientKnownRequestError) {
        if (error.code === "P2002") {
          throw new AppException(
            HttpStatus.CONFLICT,
            AppErrorCode.DUPLICATE_RESOURCE,
            "A resource with that name already exists",
          );
        }
        if (error.code === "P2003") {
          throw new AppException(
            HttpStatus.CONFLICT,
            AppErrorCode.RESOURCE_IN_USE,
            "The resource is still referenced by another record",
          );
        }
        if (error.code === "P2025") throw this.notFound();
      }
      throw error;
    }
  }
}
