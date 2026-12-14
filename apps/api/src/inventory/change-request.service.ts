import { HttpStatus, Injectable } from '@nestjs/common';
import { plainToInstance } from 'class-transformer';
import { validateSync } from 'class-validator';
import {
  AllocationStatus,
  ChangeRequestAction,
  ChangeRequestEntityType,
  ChangeRequestStatus,
  Prisma,
} from '../prisma/generated-prisma';
import { AppErrorCode } from '../common/app-error-codes';
import { AppException } from '../common/app-exception';
import { Page, paginate } from '../common/pagination';
import { PrismaService } from '../prisma/prisma.service';
import { TenantContextService } from '../tenant/tenant-context.service';
import { CreateChangeRequestDto, ChangeRequestQueryDto } from './dto/change-request.dto';
import { UpdatePropertyDto } from './dto/property.dto';
import { UpdateBuildingDto } from './dto/building.dto';
import { UpdateFloorDto } from './dto/floor.dto';
import { UpdateRoomDto } from './dto/room.dto';
import { UpdateBedDto } from './dto/bed.dto';

type ProposedValues =
  | UpdatePropertyDto
  | UpdateBuildingDto
  | UpdateFloorDto
  | UpdateRoomDto
  | UpdateBedDto;

@Injectable()
export class ChangeRequestService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly tenantContext: TenantContextService,
  ) {}

  async list(query: ChangeRequestQueryDto): Promise<Page<unknown>> {
    const tenant = this.requireTenant();
    const propertyId = query.propertyId;
    const where: Prisma.ChangeRequestWhereInput = {
      organizationId: tenant.organizationId,
      ...(propertyId ? { propertyId } : {}),
      ...(query.action ? { action: query.action } : {}),
      ...(query.status ? { status: query.status } : {}),
      ...(query.from || query.to
        ? {
            createdAt: {
              ...(query.from ? { gte: new Date(query.from) } : {}),
              ...(query.to
                ? {
                    lt: this.dayAfter(query.to),
                  }
                : {}),
            },
          }
        : {}),
    };
    if (propertyId) {
      this.assertPropertyAccess(tenant, propertyId);
    } else if (tenant.roleKey !== 'owner_admin') {
      throw this.notFound();
    }
    if (query.search) {
      const search = query.search;
      const contains = { contains: search, mode: 'insensitive' as const };
      const [buildings, floors, rooms, beds] = await Promise.all([
        this.prisma.building.findMany({
          where: {
            organizationId: tenant.organizationId,
            ...(propertyId ? { propertyId } : {}),
            name: contains,
          },
          select: { id: true },
        }),
        this.prisma.floor.findMany({
          where: {
            organizationId: tenant.organizationId,
            ...(propertyId ? { building: { propertyId } } : {}),
            name: contains,
          },
          select: { id: true },
        }),
        this.prisma.room.findMany({
          where: {
            organizationId: tenant.organizationId,
            ...(propertyId
              ? { floor: { building: { propertyId } } }
              : {}),
            name: contains,
          },
          select: { id: true },
        }),
        this.prisma.bed.findMany({
          where: {
            organizationId: tenant.organizationId,
            ...(propertyId
              ? { room: { floor: { building: { propertyId } } } }
              : {}),
            name: contains,
          },
          select: { id: true },
        }),
      ]);
      const entityIds = [
        ...buildings,
        ...floors,
        ...rooms,
        ...beds,
      ].map(({ id }) => id);
      where.OR = [
        { entityId: { contains: search, mode: 'insensitive' } },
        ...(entityIds.length > 0 ? [{ entityId: { in: entityIds } }] : []),
        ...(search.toLowerCase().includes('deleted')
          ? [{ propertyId: null }]
          : []),
        {
          property: {
            is: {
              organizationId: tenant.organizationId,
              name: contains,
            },
          },
        },
      ];
    }
    return paginate(
      query.page,
      query.limit,
      (skip, take) =>
        this.prisma.changeRequest.findMany({
          where,
          skip,
          take,
          orderBy: { createdAt: 'desc' },
          include: {
            property: { select: { id: true, name: true } },
            requester: { select: { id: true, name: true, email: true } },
            reviewer: { select: { id: true, name: true, email: true } },
          },
        }),
      () => this.prisma.changeRequest.count({ where }),
    );
  }

  async summary(propertyId?: string) {
    const tenant = this.requireTenant();
    if (propertyId) {
      this.assertPropertyAccess(tenant, propertyId);
    } else if (tenant.roleKey !== 'owner_admin') {
      throw this.notFound();
    }
    const scope: Prisma.ChangeRequestWhereInput = {
      organizationId: tenant.organizationId,
      ...(propertyId ? { propertyId } : {}),
    };
    const [total, pending, approved, rejected, cancelled] = await Promise.all([
      this.prisma.changeRequest.count({ where: scope }),
      this.prisma.changeRequest.count({
        where: { ...scope, status: ChangeRequestStatus.PENDING },
      }),
      this.prisma.changeRequest.count({
        where: { ...scope, status: ChangeRequestStatus.APPROVED },
      }),
      this.prisma.changeRequest.count({
        where: { ...scope, status: ChangeRequestStatus.REJECTED },
      }),
      this.prisma.changeRequest.count({
        where: { ...scope, status: ChangeRequestStatus.CANCELLED },
      }),
    ]);
    return { total, pending, approved, rejected, cancelled };
  }

  async get(requestId: string) {
    const tenant = this.requireTenant();
    const request = await this.prisma.changeRequest.findFirst({
      where: { id: requestId, organizationId: tenant.organizationId },
      include: {
        property: { select: { id: true, name: true } },
        requester: { select: { id: true, name: true, email: true } },
        reviewer: { select: { id: true, name: true, email: true } },
      },
    });
    if (!request) throw this.notFound();
    if (request.propertyId) {
      this.assertPropertyAccess(tenant, request.propertyId);
    } else if (tenant.roleKey !== 'owner_admin') {
      throw this.notFound();
    }
    const currentValues = await this.currentValues(
      tenant.organizationId,
      request.propertyId,
      request.entityType,
      request.entityId,
    );
    return { ...request, currentValues };
  }

  async create(input: CreateChangeRequestDto, actorUserId: string) {
    const tenant = this.requireTenant();
    if (tenant.userId !== actorUserId) throw this.notFound();
    this.assertPropertyAccess(tenant, input.propertyId);

    const proposedValues = this.parseProposedValues(
      input.entityType,
      input.action,
      input.proposedValues,
    );
    return this.prisma.$transaction(async (transaction) => {
      const propertyId = await this.findEntityPropertyId(
        transaction,
        tenant.organizationId,
        input.entityType,
        input.entityId,
      );
      if (!propertyId || propertyId !== input.propertyId) throw this.notFound();
      if (input.action === ChangeRequestAction.DELETE) {
        await this.assertCanDelete(
          transaction,
          tenant.organizationId,
          input.entityType,
          input.entityId,
        );
      }

      return transaction.changeRequest.create({
        data: {
          organizationId: tenant.organizationId,
          propertyId,
          entityType: input.entityType,
          entityId: input.entityId,
          action: input.action,
          proposedValues: proposedValues as Prisma.InputJsonValue | undefined,
          reason: input.reason,
          requestedBy: actorUserId,
        },
      });
    });
  }

  async approve(
    requestId: string,
    reason: string,
    reviewerUserId: string,
  ) {
    const tenant = this.requireOwner();
    if (tenant.userId !== reviewerUserId) throw this.notFound();
    return this.prisma.$transaction(async (transaction) => {
      const request = await this.getPendingRequest(
        transaction,
        tenant.organizationId,
        requestId,
      );
      await this.applyChange(transaction, request, reviewerUserId);
      const reviewedAt = new Date();
      const updated = await transaction.changeRequest.update({
        where: { id: request.id },
        data: {
          status: ChangeRequestStatus.APPROVED,
          reviewedBy: reviewerUserId,
          reviewedAt,
          rejectionReason: null,
        },
      });
      await transaction.auditEvent.create({
        data: {
          organizationId: tenant.organizationId,
          propertyId:
            request.entityType === ChangeRequestEntityType.PROPERTY &&
            request.action === ChangeRequestAction.DELETE
              ? null
              : request.propertyId,
          actorUserId: reviewerUserId,
          action: 'inventory.change_request.approved',
          entityType: request.entityType,
          entityId: request.entityId,
          reason,
          metadata: {
            changeRequestId: request.id,
            requestAction: request.action,
            proposedValues: request.proposedValues ?? undefined,
          },
        },
      });
      return updated;
    });
  }

  async reject(
    requestId: string,
    reason: string,
    reviewerUserId: string,
  ) {
    const tenant = this.requireOwner();
    if (tenant.userId !== reviewerUserId) throw this.notFound();
    return this.prisma.$transaction(async (transaction) => {
      const request = await this.getPendingRequest(
        transaction,
        tenant.organizationId,
        requestId,
      );
      const reviewedAt = new Date();
      const updated = await transaction.changeRequest.update({
        where: { id: request.id },
        data: {
          status: ChangeRequestStatus.REJECTED,
          reviewedBy: reviewerUserId,
          reviewedAt,
          rejectionReason: reason,
        },
      });
      await transaction.auditEvent.create({
        data: {
          organizationId: tenant.organizationId,
          propertyId: request.propertyId,
          actorUserId: reviewerUserId,
          action: 'inventory.change_request.rejected',
          entityType: request.entityType,
          entityId: request.entityId,
          reason,
          metadata: { changeRequestId: request.id },
        },
      });
      return updated;
    });
  }

  private async getPendingRequest(
    transaction: Prisma.TransactionClient,
    organizationId: string,
    requestId: string,
  ) {
    const request = await transaction.changeRequest.findFirst({
      where: {
        id: requestId,
        organizationId,
        status: ChangeRequestStatus.PENDING,
      },
    });
    if (!request) throw this.notFound();
    return request;
  }

  private async applyChange(
    transaction: Prisma.TransactionClient,
    request: Prisma.ChangeRequestGetPayload<object>,
    actorUserId: string,
  ): Promise<void> {
    const { organizationId, entityId, entityType, action, propertyId } = request;
    if (!propertyId) throw this.notFound();
    const currentPropertyId = await this.findEntityPropertyId(
      transaction,
      organizationId,
      entityType,
      entityId,
    );
    if (currentPropertyId !== propertyId) throw this.notFound();

    if (action === ChangeRequestAction.DELETE) {
      await this.assertCanDelete(
        transaction,
        organizationId,
        entityType,
        entityId,
      );
      await this.deleteEntity(
        transaction,
        organizationId,
        entityType,
        entityId,
        propertyId,
        request.id,
        actorUserId,
      );
      return;
    }

    const values = this.parseProposedValues(
      entityType,
      action,
      this.jsonObject(request.proposedValues),
    );
    switch (entityType) {
      case ChangeRequestEntityType.PROPERTY: {
        const result = await transaction.property.updateMany({
          where: { id: entityId, organizationId },
          data: values as UpdatePropertyDto,
        });
        if (result.count !== 1) throw this.notFound();
        return;
      }
      case ChangeRequestEntityType.BUILDING: {
        const result = await transaction.building.updateMany({
          where: { id: entityId, organizationId, propertyId },
          data: values as UpdateBuildingDto,
        });
        if (result.count !== 1) throw this.notFound();
        return;
      }
      case ChangeRequestEntityType.FLOOR: {
        const result = await transaction.floor.updateMany({
          where: {
            id: entityId,
            organizationId,
            building: { propertyId },
          },
          data: values as UpdateFloorDto,
        });
        if (result.count !== 1) throw this.notFound();
        return;
      }
      case ChangeRequestEntityType.ROOM: {
        const room = await transaction.room.findFirst({
          where: {
            id: entityId,
            organizationId,
            floor: { building: { propertyId } },
          },
          select: { capacity: true },
        });
        if (!room) throw this.notFound();
        const roomValues = values as UpdateRoomDto;
        if (
          roomValues.capacity !== undefined &&
          (await transaction.bed.count({
            where: { organizationId, roomId: entityId },
          })) > roomValues.capacity
        ) {
          throw this.conflict(
            AppErrorCode.CAPACITY_EXCEEDED,
            'Room capacity cannot be lower than its existing bed count',
          );
        }
        const result = await transaction.room.updateMany({
          where: {
            id: entityId,
            organizationId,
            floor: { building: { propertyId } },
          },
          data: roomValues,
        });
        if (result.count !== 1) throw this.notFound();
        return;
      }
      case ChangeRequestEntityType.BED: {
        const bedValues = values as UpdateBedDto;
        const result = await transaction.bed.updateMany({
          where: {
            id: entityId,
            organizationId,
            room: { floor: { building: { propertyId } } },
          },
          data: {
            ...(bedValues.name !== undefined ? { name: bedValues.name } : {}),
            ...(bedValues.monthlyRentPaise !== undefined
              ? { monthlyRentPaise: BigInt(bedValues.monthlyRentPaise) }
              : {}),
            ...(bedValues.depositAmountPaise !== undefined
              ? { depositAmountPaise: BigInt(bedValues.depositAmountPaise) }
              : {}),
            ...(bedValues.isActive !== undefined
              ? { isActive: bedValues.isActive }
              : {}),
          },
        });
        if (result.count !== 1) throw this.notFound();
      }
    }
  }

  private async assertCanDelete(
    transaction: Prisma.TransactionClient,
    organizationId: string,
    entityType: ChangeRequestEntityType,
    entityId: string,
  ): Promise<void> {
    if (entityType === ChangeRequestEntityType.PROPERTY) {
      const property = await transaction.property.findFirst({
        where: { id: entityId, organizationId },
        select: {
          name: true,
          intakeLastSyncAt: true,
          intakeLastSyncRowCount: true,
          intakeLastSyncError: true,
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
              changeRequests: {
                where: { status: { not: ChangeRequestStatus.PENDING } },
              },
            },
          },
        },
      });
      if (!property) throw this.notFound();
      const hasOperationalHistory =
        property.intakeLastSyncAt !== null ||
        property.intakeLastSyncRowCount > 0 ||
        property.intakeLastSyncError !== null ||
        Object.values(property._count).some((count) => count > 0);
      if (hasOperationalHistory) {
        const blockers = [
          property._count.buildings > 0 ? 'inventory' : null,
          property._count.tenants > 0 || property._count.bookings > 0
            ? 'tenant or booking records'
            : null,
          property._count.assignments > 0 ? 'staff assignments' : null,
          property._count.leads > 0 ||
              property._count.complaints > 0 ||
              property._count.visitors > 0 ||
              property._count.notices > 0 ||
              property._count.expenses > 0
            ? 'financial or operational records'
            : null,
          property._count.auditEvents > 0 ||
              property._count.changeRequests > 0 ||
              property._count.intakeRequests > 0 ||
              property.intakeLastSyncAt !== null ||
              property.intakeLastSyncRowCount > 0 ||
              property.intakeLastSyncError !== null
            ? 'audit or request history'
            : null,
        ].filter((value): value is string => value !== null);
        throw this.conflict(
          AppErrorCode.RESOURCE_IN_USE,
          `This property cannot be permanently deleted because it has ${blockers.join(', ')}. Deactivate it through a property change request to retain its history.`,
        );
      }
      return;
    }

    if (entityType === ChangeRequestEntityType.BUILDING) {
      const count = await transaction.floor.count({
        where: { organizationId, buildingId: entityId },
      });
      if (count > 0) throw this.conflict(AppErrorCode.RESOURCE_IN_USE, 'A building with floors cannot be deleted');
      return;
    }

    if (entityType === ChangeRequestEntityType.FLOOR) {
      const count = await transaction.room.count({
        where: { organizationId, floorId: entityId },
      });
      if (count > 0) throw this.conflict(AppErrorCode.RESOURCE_IN_USE, 'A floor with rooms cannot be deleted');
      return;
    }

    if (entityType === ChangeRequestEntityType.ROOM) {
      const activeAllocations = await transaction.allocation.count({
        where: {
          organizationId,
          status: AllocationStatus.ACTIVE,
          startedAt: { lte: new Date() },
          OR: [{ endedAt: null }, { endedAt: { gt: new Date() } }],
          bed: { roomId: entityId },
        },
      });
      if (activeAllocations > 0) {
        throw this.conflict(AppErrorCode.RESOURCE_IN_USE, 'A room with active allocations cannot be deleted');
      }
      const count = await transaction.bed.count({
        where: { organizationId, roomId: entityId },
      });
      if (count > 0) throw this.conflict(AppErrorCode.RESOURCE_IN_USE, 'A room with beds cannot be deleted');
      return;
    }

    const activeAllocations = await transaction.allocation.count({
      where: {
        organizationId,
        status: AllocationStatus.ACTIVE,
        startedAt: { lte: new Date() },
        OR: [{ endedAt: null }, { endedAt: { gt: new Date() } }],
        bedId: entityId,
      },
    });
    if (activeAllocations > 0) {
      throw this.conflict(AppErrorCode.RESOURCE_IN_USE, 'An occupied bed cannot be deleted');
    }
    const allocations = await transaction.allocation.count({
      where: { organizationId, bedId: entityId },
    });
    if (allocations > 0) {
      throw this.conflict(AppErrorCode.RESOURCE_IN_USE, 'A bed with allocation history cannot be deleted');
    }
  }

  private async deleteEntity(
    transaction: Prisma.TransactionClient,
    organizationId: string,
    entityType: ChangeRequestEntityType,
    entityId: string,
    propertyId: string,
    currentRequestId: string,
    actorUserId: string,
  ): Promise<void> {
    const cancellationReason =
      entityType === ChangeRequestEntityType.PROPERTY
        ? 'Property was deleted before this request could be reviewed'
        : 'Inventory record was deleted before this request could be reviewed';
    const pendingWhere: Prisma.ChangeRequestWhereInput = {
      organizationId,
      status: ChangeRequestStatus.PENDING,
      ...(entityType === ChangeRequestEntityType.PROPERTY
        ? { propertyId: entityId }
        : { entityType, entityId }),
      id: { not: currentRequestId },
    };
    const pendingRequests = await transaction.changeRequest.findMany({
      where: pendingWhere,
      select: { id: true, entityType: true, entityId: true },
    });
    if (pendingRequests.length > 0) {
      await transaction.changeRequest.updateMany({
        where: pendingWhere,
        data: {
          status: ChangeRequestStatus.CANCELLED,
          reviewedBy: actorUserId,
          reviewedAt: new Date(),
          rejectionReason: cancellationReason,
        },
      });
      for (const pendingRequest of pendingRequests) {
        await transaction.auditEvent.create({
          data: {
            organizationId,
            propertyId:
              entityType === ChangeRequestEntityType.PROPERTY
                ? null
                : propertyId,
            actorUserId,
            action: 'inventory.change_request.cancelled',
            entityType: pendingRequest.entityType,
            entityId: pendingRequest.entityId,
            reason: cancellationReason,
            metadata: {
              changeRequestId: pendingRequest.id,
              deletedEntityType: entityType,
              deletedEntityId: entityId,
              propertyId,
            },
          },
        });
      }
    }

    const where = { id: entityId, organizationId };
    let count = 0;
    switch (entityType) {
      case ChangeRequestEntityType.PROPERTY:
        count = (await transaction.property.deleteMany({ where })).count;
        break;
      case ChangeRequestEntityType.BUILDING:
        count = (await transaction.building.deleteMany({ where })).count;
        break;
      case ChangeRequestEntityType.FLOOR:
        count = (await transaction.floor.deleteMany({ where })).count;
        break;
      case ChangeRequestEntityType.ROOM:
        count = (await transaction.room.deleteMany({ where })).count;
        break;
      case ChangeRequestEntityType.BED:
        count = (await transaction.bed.deleteMany({ where })).count;
        break;
    }
    if (count !== 1) throw this.notFound();
  }

  private dayAfter(value: string): Date {
    const date = new Date(value);
    date.setUTCDate(date.getUTCDate() + 1);
    return date;
  }

  private async currentValues(
    organizationId: string,
    propertyId: string | null,
    entityType: ChangeRequestEntityType,
    entityId: string,
  ): Promise<Record<string, unknown> | null> {
    switch (entityType) {
      case ChangeRequestEntityType.PROPERTY: {
        const property = await this.prisma.property.findFirst({
          where: { id: entityId, organizationId },
          select: {
            name: true,
            address: true,
            type: true,
            imageUrl: true,
            isActive: true,
            isPublished: true,
          },
        });
        return property;
      }
      case ChangeRequestEntityType.BUILDING: {
        if (!propertyId) return null;
        return this.prisma.building.findFirst({
          where: { id: entityId, organizationId, propertyId },
          select: { name: true, isActive: true },
        });
      }
      case ChangeRequestEntityType.FLOOR: {
        if (!propertyId) return null;
        return this.prisma.floor.findFirst({
          where: {
            id: entityId,
            organizationId,
            building: { propertyId },
          },
          select: { name: true, level: true, isActive: true },
        });
      }
      case ChangeRequestEntityType.ROOM: {
        if (!propertyId) return null;
        return this.prisma.room.findFirst({
          where: {
            id: entityId,
            organizationId,
            floor: { building: { propertyId } },
          },
          select: { name: true, capacity: true, amenities: true, isActive: true },
        });
      }
      case ChangeRequestEntityType.BED: {
        if (!propertyId) return null;
        const bed = await this.prisma.bed.findFirst({
          where: {
            id: entityId,
            organizationId,
            room: { floor: { building: { propertyId } } },
          },
          select: {
            name: true,
            monthlyRentPaise: true,
            depositAmountPaise: true,
            isActive: true,
          },
        });
        if (!bed) return null;
        return {
          ...bed,
          monthlyRentPaise:
            bed.monthlyRentPaise?.toString() ?? null,
          depositAmountPaise: bed.depositAmountPaise.toString(),
        };
      }
    }
  }

  private async findEntityPropertyId(
    transaction: Prisma.TransactionClient,
    organizationId: string,
    entityType: ChangeRequestEntityType,
    entityId: string,
  ): Promise<string | null> {
    switch (entityType) {
      case ChangeRequestEntityType.PROPERTY:
        return (
          await transaction.property.findFirst({
            where: { id: entityId, organizationId },
            select: { id: true },
          })
        )?.id ?? null;
      case ChangeRequestEntityType.BUILDING:
        return (
          await transaction.building.findFirst({
            where: { id: entityId, organizationId },
            select: { propertyId: true },
          })
        )?.propertyId ?? null;
      case ChangeRequestEntityType.FLOOR:
        return (
          await transaction.floor.findFirst({
            where: {
              id: entityId,
              organizationId,
              building: { organizationId },
            },
            select: { building: { select: { propertyId: true } } },
          })
        )?.building.propertyId ?? null;
      case ChangeRequestEntityType.ROOM:
        return (
          await transaction.room.findFirst({
            where: {
              id: entityId,
              organizationId,
              floor: { organizationId, building: { organizationId } },
            },
            select: {
              floor: {
                select: { building: { select: { propertyId: true } } },
              },
            },
          })
        )?.floor.building.propertyId ?? null;
      case ChangeRequestEntityType.BED:
        return (
          await transaction.bed.findFirst({
            where: {
              id: entityId,
              organizationId,
              room: {
                organizationId,
                floor: { organizationId, building: { organizationId } },
              },
            },
            select: {
              room: {
                select: {
                  floor: {
                    select: { building: { select: { propertyId: true } } },
                  },
                },
              },
            },
          })
        )?.room.floor.building.propertyId ?? null;
    }
  }

  private parseProposedValues(
    entityType: ChangeRequestEntityType,
    action: ChangeRequestAction,
    input: Record<string, unknown> | undefined,
  ): ProposedValues | undefined {
    if (action === ChangeRequestAction.DELETE) return undefined;
    if (!input || Object.keys(input).length === 0) {
      throw new AppException(
        HttpStatus.BAD_REQUEST,
        AppErrorCode.EMPTY_UPDATE,
        'Proposed values are required for a modify request',
      );
    }
    const dto = {
      [ChangeRequestEntityType.PROPERTY]: UpdatePropertyDto,
      [ChangeRequestEntityType.BUILDING]: UpdateBuildingDto,
      [ChangeRequestEntityType.FLOOR]: UpdateFloorDto,
      [ChangeRequestEntityType.ROOM]: UpdateRoomDto,
      [ChangeRequestEntityType.BED]: UpdateBedDto,
    }[entityType];
    const instance = plainToInstance(dto, input);
    const errors = validateSync(instance, {
      whitelist: true,
      forbidNonWhitelisted: true,
    });
    if (errors.length > 0) {
      throw new AppException(
        HttpStatus.BAD_REQUEST,
        AppErrorCode.VALIDATION_FAILED,
        'Proposed values are invalid',
      );
    }
    if (!Object.values(instance).some((value) => value !== undefined)) {
      throw new AppException(
        HttpStatus.BAD_REQUEST,
        AppErrorCode.EMPTY_UPDATE,
        'At least one proposed value must be provided',
      );
    }
    return instance as ProposedValues;
  }

  private jsonObject(value: Prisma.JsonValue | null): Record<string, unknown> | undefined {
    if (value === null || typeof value !== 'object' || Array.isArray(value)) {
      return undefined;
    }
    return value as Record<string, unknown>;
  }

  private assertPropertyAccess(
    tenant: NonNullable<ReturnType<TenantContextService['current']>>,
    propertyId: string | undefined,
  ): void {
    if (
      !propertyId ||
      (tenant.roleKey !== 'owner_admin' &&
        !tenant.propertyIds.includes(propertyId))
    ) {
      throw this.notFound();
    }
  }

  private requireTenant() {
    const tenant = this.tenantContext.current();
    if (!tenant) {
      throw new AppException(
        HttpStatus.FORBIDDEN,
        AppErrorCode.FORBIDDEN,
        'Tenant context is required',
      );
    }
    return tenant;
  }

  private requireOwner() {
    const tenant = this.requireTenant();
    if (tenant.roleKey !== 'owner_admin') throw this.notFound();
    return tenant;
  }

  private notFound(): AppException {
    return new AppException(
      HttpStatus.NOT_FOUND,
      AppErrorCode.NOT_FOUND,
      'Resource not found',
    );
  }

  private conflict(code: AppErrorCode, message: string): AppException {
    return new AppException(HttpStatus.CONFLICT, code, message);
  }
}
