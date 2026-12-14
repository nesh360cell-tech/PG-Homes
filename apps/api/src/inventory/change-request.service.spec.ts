import 'reflect-metadata';
import {
  ChangeRequestAction,
  ChangeRequestEntityType,
  ChangeRequestStatus,
} from '../prisma/generated-prisma';
import { PrismaService } from '../prisma/prisma.service';
import { TenantContextService } from '../tenant/tenant-context.service';
import {
  ChangeRequestQueryDto,
  CreateChangeRequestDto,
} from './dto/change-request.dto';
import { ChangeRequestService } from './change-request.service';

describe('ChangeRequestService', () => {
  const manager = {
    userId: 'manager-a',
    membershipId: 'membership-a',
    roleId: 'role-manager',
    organizationId: 'org-a',
    roleKey: 'manager',
    propertyIds: ['property-a'],
  };
  const owner = {
    ...manager,
    userId: 'owner-a',
    roleId: 'role-owner',
    roleKey: 'owner_admin',
    propertyIds: [],
  };

  it('filters requests by record search, action, status, and date range', async () => {
    const findMany = jest.fn().mockResolvedValue([]);
    const prisma = {
      changeRequest: {
        findMany,
        count: jest.fn().mockResolvedValue(0),
      },
      building: { findMany: jest.fn().mockResolvedValue([]) },
      floor: { findMany: jest.fn().mockResolvedValue([]) },
      room: { findMany: jest.fn().mockResolvedValue([{ id: 'room-a' }]) },
      bed: { findMany: jest.fn().mockResolvedValue([{ id: 'bed-a' }]) },
    };
    const service = new ChangeRequestService(
      prisma as unknown as PrismaService,
      { current: () => manager } as unknown as TenantContextService,
    );
    const query = Object.assign(new ChangeRequestQueryDto(), {
      page: 1,
      limit: 10,
      propertyId: 'property-a',
      search: 'room',
      action: ChangeRequestAction.MODIFY,
      status: ChangeRequestStatus.PENDING,
      from: '2026-03-01',
      to: '2026-03-15',
    });

    await service.list(query);

    expect(findMany).toHaveBeenCalledWith(
      expect.objectContaining({
        where: expect.objectContaining({
          organizationId: 'org-a',
          propertyId: 'property-a',
          action: ChangeRequestAction.MODIFY,
          status: ChangeRequestStatus.PENDING,
          createdAt: {
            gte: new Date('2026-03-01'),
            lt: new Date('2026-03-16'),
          },
          OR: expect.arrayContaining([
            { entityId: { contains: 'room', mode: 'insensitive' } },
            { entityId: { in: ['room-a', 'bed-a'] } },
          ]),
        }),
      }),
    );
    expect(prisma.room.findMany).toHaveBeenCalledWith(
      expect.objectContaining({
        where: expect.objectContaining({
          organizationId: 'org-a',
          floor: { building: { propertyId: 'property-a' } },
        }),
      }),
    );
  });

  it('returns request totals within the authenticated property scope', async () => {
    const count = jest
      .fn()
      .mockResolvedValueOnce(7)
      .mockResolvedValueOnce(3)
      .mockResolvedValueOnce(2)
      .mockResolvedValueOnce(2)
      .mockResolvedValueOnce(0);
    const prisma = { changeRequest: { count } };
    const service = new ChangeRequestService(
      prisma as unknown as PrismaService,
      { current: () => manager } as unknown as TenantContextService,
    );

    await expect(service.summary('property-a')).resolves.toEqual({
      total: 7,
      pending: 3,
      approved: 2,
      rejected: 2,
      cancelled: 0,
    });
    expect(count).toHaveBeenCalledWith(
      expect.objectContaining({
        where: expect.objectContaining({
          organizationId: 'org-a',
          propertyId: 'property-a',
        }),
      }),
    );
  });

  it('does not expose organization-wide totals to an unscoped manager', async () => {
    const count = jest.fn();
    const prisma = { changeRequest: { count } };
    const service = new ChangeRequestService(
      prisma as unknown as PrismaService,
      { current: () => manager } as unknown as TenantContextService,
    );

    await expect(service.summary()).rejects.toMatchObject({ status: 404 });
    expect(count).not.toHaveBeenCalled();
  });

  it('returns current entity values only inside the manager property scope', async () => {
    const request = {
      id: 'request-a',
      organizationId: 'org-a',
      propertyId: 'property-a',
      entityType: ChangeRequestEntityType.BED,
      entityId: 'bed-a',
      property: { id: 'property-a', name: 'Oak Tree Homes' },
      requester: null,
      reviewer: null,
    };
    const prisma = {
      changeRequest: { findFirst: jest.fn().mockResolvedValue(request) },
      bed: {
        findFirst: jest.fn().mockResolvedValue({
          name: 'Bed 1',
          monthlyRentPaise: 620000n,
          depositAmountPaise: 1000000n,
          isActive: true,
        }),
      },
    };
    const service = new ChangeRequestService(
      prisma as unknown as PrismaService,
      { current: () => manager } as unknown as TenantContextService,
    );

    await expect(service.get('request-a')).resolves.toMatchObject({
      id: 'request-a',
      currentValues: {
        name: 'Bed 1',
        monthlyRentPaise: '620000',
        depositAmountPaise: '1000000',
      },
    });
    expect(prisma.bed.findFirst).toHaveBeenCalledWith(
      expect.objectContaining({
        where: expect.objectContaining({
          id: 'bed-a',
          organizationId: 'org-a',
          room: { floor: { building: { propertyId: 'property-a' } } },
        }),
      }),
    );
  });

  it('hides requests for properties outside the manager assignment', async () => {
    const transaction = {};
    const prisma = {
      $transaction: jest.fn(
        (operation: (tx: typeof transaction) => Promise<unknown>) =>
          operation(transaction),
      ),
    };
    const service = new ChangeRequestService(
      prisma as unknown as PrismaService,
      { current: () => manager } as unknown as TenantContextService,
    );
    const input = Object.assign(new CreateChangeRequestDto(), {
      propertyId: 'property-outside-scope',
      entityType: ChangeRequestEntityType.BED,
      entityId: 'bed-a',
      action: ChangeRequestAction.DELETE,
      reason: 'Remove unused bed',
    });

    await expect(service.create(input, manager.userId)).rejects.toMatchObject({
      status: 404,
    });
    expect(prisma.$transaction).not.toHaveBeenCalled();
  });

  it('blocks a delete request for an occupied bed', async () => {
    const transaction = {
      bed: {
        findFirst: jest.fn().mockResolvedValue({
          room: { floor: { building: { propertyId: 'property-a' } } },
        }),
      },
      allocation: { count: jest.fn().mockResolvedValue(1) },
      changeRequest: { create: jest.fn() },
    };
    const prisma = {
      $transaction: jest.fn(
        (operation: (tx: typeof transaction) => Promise<unknown>) =>
          operation(transaction),
      ),
    };
    const service = new ChangeRequestService(
      prisma as unknown as PrismaService,
      { current: () => manager } as unknown as TenantContextService,
    );
    const input = Object.assign(new CreateChangeRequestDto(), {
      propertyId: 'property-a',
      entityType: ChangeRequestEntityType.BED,
      entityId: 'bed-a',
      action: ChangeRequestAction.DELETE,
      reason: 'Remove bed',
    });

    await expect(service.create(input, manager.userId)).rejects.toMatchObject({
      status: 409,
    });
    expect(transaction.changeRequest.create).not.toHaveBeenCalled();
  });

  it('does not let a request point at an entity in another property', async () => {
    const transaction = {
      bed: {
        findFirst: jest.fn().mockResolvedValue({
          room: { floor: { building: { propertyId: 'property-b' } } },
        }),
      },
      changeRequest: { create: jest.fn() },
    };
    const prisma = {
      $transaction: jest.fn(
        (operation: (tx: typeof transaction) => Promise<unknown>) =>
          operation(transaction),
      ),
    };
    const service = new ChangeRequestService(
      prisma as unknown as PrismaService,
      { current: () => manager } as unknown as TenantContextService,
    );
    const input = Object.assign(new CreateChangeRequestDto(), {
      propertyId: 'property-a',
      entityType: ChangeRequestEntityType.BED,
      entityId: 'bed-a',
      action: ChangeRequestAction.MODIFY,
      proposedValues: { name: 'Bed 4' },
      reason: 'Rename a bed',
    });

    await expect(service.create(input, manager.userId)).rejects.toMatchObject({
      status: 404,
    });
    expect(transaction.changeRequest.create).not.toHaveBeenCalled();
  });

  it('does not allow a manager to approve requests', async () => {
    const prisma = {
      $transaction: jest.fn(),
    };
    const service = new ChangeRequestService(
      prisma as unknown as PrismaService,
      { current: () => manager } as unknown as TenantContextService,
    );

    await expect(
      service.approve('request-a', 'Reviewed', manager.userId),
    ).rejects.toMatchObject({ status: 404 });
    expect(prisma.$transaction).not.toHaveBeenCalled();
  });

  it('applies an approved deletion and audit event in one transaction', async () => {
    const request = {
      id: 'request-a',
      organizationId: 'org-a',
      propertyId: 'property-a',
      entityType: ChangeRequestEntityType.BED,
      entityId: 'bed-a',
      action: ChangeRequestAction.DELETE,
      proposedValues: null,
      status: ChangeRequestStatus.PENDING,
    };
    const transaction = {
      changeRequest: {
        findFirst: jest.fn().mockResolvedValue(request),
        findMany: jest.fn().mockResolvedValue([
          {
            id: 'request-b',
            entityType: ChangeRequestEntityType.BED,
            entityId: 'bed-a',
          },
        ]),
        updateMany: jest.fn().mockResolvedValue({ count: 1 }),
        update: jest.fn().mockResolvedValue({
          ...request,
          status: ChangeRequestStatus.APPROVED,
        }),
      },
      bed: {
        findFirst: jest.fn().mockResolvedValue({
          room: { floor: { building: { propertyId: 'property-a' } } },
        }),
        deleteMany: jest.fn().mockResolvedValue({ count: 1 }),
      },
      allocation: { count: jest.fn().mockResolvedValue(0) },
      auditEvent: { create: jest.fn().mockResolvedValue({}) },
    };
    const prisma = {
      $transaction: jest.fn(
        (operation: (tx: typeof transaction) => Promise<unknown>) =>
          operation(transaction),
      ),
    };
    const service = new ChangeRequestService(
      prisma as unknown as PrismaService,
      { current: () => owner } as unknown as TenantContextService,
    );

    await expect(
      service.approve(request.id, 'Approved after review', owner.userId),
    ).resolves.toMatchObject({ status: ChangeRequestStatus.APPROVED });
    expect(transaction.bed.deleteMany).toHaveBeenCalledWith({
      where: { id: 'bed-a', organizationId: 'org-a' },
    });
    expect(transaction.changeRequest.findMany).toHaveBeenCalledWith({
      where: {
        organizationId: 'org-a',
        status: ChangeRequestStatus.PENDING,
        entityType: ChangeRequestEntityType.BED,
        entityId: 'bed-a',
        id: { not: 'request-a' },
      },
      select: { id: true, entityType: true, entityId: true },
    });
    expect(transaction.changeRequest.updateMany).toHaveBeenCalledWith({
      where: expect.objectContaining({
        status: ChangeRequestStatus.PENDING,
        entityId: 'bed-a',
      }),
      data: expect.objectContaining({
        status: ChangeRequestStatus.CANCELLED,
        reviewedBy: owner.userId,
        rejectionReason: expect.stringContaining('deleted'),
      }),
    });
    expect(transaction.auditEvent.create).toHaveBeenCalledWith(
      expect.objectContaining({
        data: expect.objectContaining({
          action: 'inventory.change_request.cancelled',
          entityId: 'bed-a',
          reason: expect.stringContaining('deleted'),
        }),
      }),
    );
    expect(transaction.auditEvent.create).toHaveBeenCalledWith(
      expect.objectContaining({
        data: expect.objectContaining({
          organizationId: 'org-a',
          propertyId: 'property-a',
          actorUserId: owner.userId,
          action: 'inventory.change_request.approved',
          reason: 'Approved after review',
        }),
      }),
    );
    expect(prisma.$transaction).toHaveBeenCalledTimes(1);
  });

  it('cancels pending requests when approving property deletion and preserves prior outcomes', async () => {
    const request = {
      id: 'property-delete-request',
      organizationId: 'org-a',
      propertyId: 'property-a',
      entityType: ChangeRequestEntityType.PROPERTY,
      entityId: 'property-a',
      action: ChangeRequestAction.DELETE,
      proposedValues: null,
      status: ChangeRequestStatus.PENDING,
    };
    const pending = {
      id: 'pending-property-change',
      entityType: ChangeRequestEntityType.PROPERTY,
      entityId: 'property-a',
    };
    const propertyRecord = {
      id: 'property-a',
      name: 'Owner-created PG',
      intakeLastSyncAt: null,
      intakeLastSyncRowCount: 0,
      intakeLastSyncError: null,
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
        changeRequests: 0,
      },
    };
    const transaction = {
      changeRequest: {
        findFirst: jest.fn().mockResolvedValue(request),
        findMany: jest.fn().mockResolvedValue([pending]),
        updateMany: jest.fn().mockResolvedValue({ count: 1 }),
        update: jest.fn().mockResolvedValue({
          ...request,
          propertyId: null,
          status: ChangeRequestStatus.APPROVED,
        }),
      },
      property: {
        findFirst: jest
          .fn()
          .mockResolvedValueOnce({ id: 'property-a' })
          .mockResolvedValueOnce(propertyRecord),
        deleteMany: jest.fn().mockResolvedValue({ count: 1 }),
      },
      auditEvent: { create: jest.fn().mockResolvedValue({}) },
    };
    const prisma = {
      $transaction: jest.fn(
        (operation: (tx: typeof transaction) => Promise<unknown>) =>
          operation(transaction),
      ),
    };
    const service = new ChangeRequestService(
      prisma as unknown as PrismaService,
      { current: () => owner } as unknown as TenantContextService,
    );

    await expect(
      service.approve(request.id, 'Delete empty property', owner.userId),
    ).resolves.toMatchObject({
      status: ChangeRequestStatus.APPROVED,
      propertyId: null,
    });

    expect(transaction.changeRequest.findMany).toHaveBeenCalledWith({
      where: {
        organizationId: 'org-a',
        status: ChangeRequestStatus.PENDING,
        propertyId: 'property-a',
        id: { not: request.id },
      },
      select: { id: true, entityType: true, entityId: true },
    });
    expect(transaction.changeRequest.updateMany).toHaveBeenCalledWith(
      expect.objectContaining({
        where: expect.objectContaining({
          propertyId: 'property-a',
          status: ChangeRequestStatus.PENDING,
        }),
        data: expect.objectContaining({
          status: ChangeRequestStatus.CANCELLED,
          reviewedBy: owner.userId,
        }),
      }),
    );
    expect(transaction.property.deleteMany).toHaveBeenCalledWith({
      where: { id: 'property-a', organizationId: 'org-a' },
    });
    expect(transaction.auditEvent.create).toHaveBeenCalledWith(
      expect.objectContaining({
        data: expect.objectContaining({
          action: 'inventory.change_request.cancelled',
          propertyId: null,
        }),
      }),
    );
    expect(transaction.auditEvent.create).toHaveBeenCalledWith(
      expect.objectContaining({
        data: expect.objectContaining({
          action: 'inventory.change_request.approved',
          propertyId: null,
        }),
      }),
    );
  });
});
