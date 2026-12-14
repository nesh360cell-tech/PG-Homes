import { AppException } from '../common/app-exception';
import { OperationsService } from './operations.service';

describe('OperationsService', () => {
  const context = {
    userId: 'owner-a',
    membershipId: 'membership-a',
    roleId: 'owner-role',
    organizationId: 'org-a',
    roleKey: 'owner_admin',
    propertyIds: [],
  };

  it('returns only published public property fields', async () => {
    const prisma = {
      property: {
        findMany: jest.fn().mockResolvedValue([]),
        count: jest.fn().mockResolvedValue(0),
      },
    };
    const service = new OperationsService(
      prisma as never,
      {} as never,
      { can: jest.fn().mockResolvedValue(true) } as never,
    );

    await service.listPublicProperties({ page: 1, limit: 20 });

    expect(prisma.property.findMany).toHaveBeenCalledWith(
      expect.objectContaining({
        where: { isActive: true, isPublished: true },
        select: { id: true, name: true, address: true },
      }),
    );
  });

  it('derives the organization for a public enquiry from its published property', async () => {
    const prisma = {
      property: {
        findFirst: jest.fn().mockResolvedValue({
          id: 'property-public',
          organizationId: 'org-from-property',
        }),
      },
      lead: {
        create: jest.fn().mockResolvedValue({
          id: 'lead-a',
          status: 'NEW',
          createdAt: new Date('2026-01-01T00:00:00.000Z'),
        }),
      },
    };
    const service = new OperationsService(
      prisma as never,
      {} as never,
      { can: jest.fn().mockResolvedValue(true) } as never,
    );

    await service.createPublicEnquiry({
      propertyId: 'property-public',
      name: 'New enquiry',
      email: 'guest@example.com',
      message: 'Please share availability.',
    });

    expect(prisma.property.findFirst).toHaveBeenCalledWith({
      where: {
        id: 'property-public',
        isActive: true,
        isPublished: true,
      },
      select: { id: true, organizationId: true },
    });
    expect(prisma.lead.create).toHaveBeenCalledWith({
      data: expect.objectContaining({
        organizationId: 'org-from-property',
        propertyId: 'property-public',
      }),
      select: { id: true, status: true, createdAt: true },
    });
  });

  it('returns 404 for a complaint ID outside the organization scope', async () => {
    const transaction = {
      complaint: {
        findFirst: jest.fn().mockResolvedValue(null),
        updateMany: jest.fn(),
      },
    };
    const prisma = {
      property: {
        findFirst: jest.fn().mockResolvedValue({ id: 'property-a' }),
      },
      $transaction: jest.fn(
        (callback: (tx: typeof transaction) => Promise<unknown>) =>
          callback(transaction),
      ),
    };
    const service = new OperationsService(
      prisma as never,
      { current: () => context } as never,
      { can: jest.fn().mockResolvedValue(true) } as never,
    );

    let thrown: unknown;
    try {
      await service.updateComplaint(
        'property-a',
        'complaint-from-another-org',
        { status: 'RESOLVED' },
        'owner-a',
      );
    } catch (error) {
      thrown = error;
    }

    expect(thrown).toBeInstanceOf(AppException);
    expect((thrown as AppException).getStatus()).toBe(404);

    expect(transaction.complaint.findFirst).toHaveBeenCalledWith(
      expect.objectContaining({
        where: {
          id: 'complaint-from-another-org',
          organizationId: 'org-a',
          propertyId: 'property-a',
        },
      }),
    );
    expect(transaction.complaint.updateMany).not.toHaveBeenCalled();
  });

  it('hides properties outside the member property assignment scope', async () => {
    const managerContext = {
      ...context,
      roleKey: 'manager',
      propertyIds: ['property-a'],
    };
    const prisma = {
      property: {
        findFirst: jest.fn().mockResolvedValue({ id: 'property-b' }),
      },
      visitor: { findMany: jest.fn(), count: jest.fn() },
    };
    const service = new OperationsService(
      prisma as never,
      { current: () => managerContext } as never,
      { can: jest.fn().mockResolvedValue(true) } as never,
    );

    await expect(
      service.listVisitors('property-b', { page: 1, limit: 20 }, 'owner-a'),
    ).rejects.toMatchObject({ status: 404 });
    expect(prisma.visitor.findMany).not.toHaveBeenCalled();
  });

  it('limits ops complaint lists to tickets assigned to the signed-in user', async () => {
    const opsContext = {
      ...context,
      userId: 'ops-a',
      roleKey: 'ops',
      propertyIds: ['property-a'],
    };
    const prisma = {
      property: {
        findFirst: jest.fn().mockResolvedValue({ id: 'property-a' }),
      },
      complaint: {
        findMany: jest.fn().mockResolvedValue([]),
        count: jest.fn().mockResolvedValue(0),
      },
    };
    const service = new OperationsService(
      prisma as never,
      { current: () => opsContext } as never,
      { can: jest.fn().mockResolvedValue(true) } as never,
    );

    await service.listComplaints(
      'property-a',
      { page: 1, limit: 20 },
      'ops-a',
    );

    expect(prisma.complaint.findMany).toHaveBeenCalledWith(
      expect.objectContaining({
        where: expect.objectContaining({
          organizationId: 'org-a',
          propertyId: 'property-a',
          assigneeUserId: 'ops-a',
        }),
      }),
    );
  });

  it('includes closed tickets in resolved filters and keeps overdue active-only', async () => {
    const prisma = {
      property: {
        findFirst: jest.fn().mockResolvedValue({ id: 'property-a' }),
      },
      organization: {
        findFirst: jest.fn().mockResolvedValue({ complaintSlaHours: 48 }),
      },
      complaint: {
        findMany: jest.fn().mockResolvedValue([]),
        count: jest.fn().mockResolvedValue(0),
      },
    };
    const service = new OperationsService(
      prisma as never,
      { current: () => context } as never,
      { can: jest.fn().mockResolvedValue(true) } as never,
    );

    await service.listComplaints(
      'property-a',
      { page: 1, limit: 20, status: 'RESOLVED' },
      'owner-a',
    );
    expect(prisma.complaint.findMany).toHaveBeenLastCalledWith(
      expect.objectContaining({
        where: expect.objectContaining({
          status: { in: ['RESOLVED', 'CLOSED'] },
        }),
      }),
    );

    await service.listComplaints(
      'property-a',
      { page: 1, limit: 20, status: 'CLOSED', overdue: true },
      'owner-a',
    );
    expect(prisma.complaint.findMany).toHaveBeenLastCalledWith(
      expect.objectContaining({
        where: expect.objectContaining({
          status: { in: ['OPEN', 'IN_PROGRESS'] },
          createdAt: expect.objectContaining({ lt: expect.any(Date) }),
        }),
      }),
    );
  });

  it('hides an unassigned complaint from ops users on detail reads', async () => {
    const opsContext = {
      ...context,
      userId: 'ops-a',
      roleKey: 'ops',
      propertyIds: ['property-a'],
    };
    const prisma = {
      complaint: {
        findFirst: jest.fn().mockResolvedValue({
          id: 'complaint-a',
          organizationId: 'org-a',
          propertyId: 'property-a',
          tenantId: null,
          assigneeUserId: 'ops-b',
          messages: [],
        }),
      },
      property: {
        findFirst: jest.fn().mockResolvedValue({ id: 'property-a' }),
      },
    };
    const service = new OperationsService(
      prisma as never,
      { current: () => opsContext } as never,
      { can: jest.fn().mockResolvedValue(true) } as never,
    );

    await expect(
      service.getComplaint('property-a', 'complaint-a', 'ops-a'),
    ).rejects.toMatchObject({ status: 404 });
  });

  it('computes ticket totals, trends, resolution metrics and SLA breaches from complaints', async () => {
    const prisma = {
      property: {
        findFirst: jest.fn().mockResolvedValue({ id: 'property-a' }),
      },
      organization: {
        findFirst: jest.fn().mockResolvedValue({ complaintSlaHours: 48 }),
      },
      complaint: {
        count: jest
          .fn()
          .mockResolvedValueOnce(10)
          .mockResolvedValueOnce(2)
          .mockResolvedValueOnce(3)
          .mockResolvedValueOnce(4)
          .mockResolvedValueOnce(1),
        groupBy: jest.fn().mockResolvedValue([
          { category: 'Maintenance', _count: { _all: 6 } },
          { category: null, _count: { _all: 4 } },
        ]),
        findMany: jest
          .fn()
          .mockResolvedValueOnce([
            { createdAt: new Date() },
            { createdAt: new Date() },
          ])
          .mockResolvedValueOnce([
            {
              createdAt: new Date('2026-12-01T00:00:00.000Z'),
              resolvedAt: new Date('2026-12-02T00:00:00.000Z'),
              updatedAt: new Date('2026-12-02T00:00:00.000Z'),
            },
            {
              createdAt: new Date('2026-12-01T00:00:00.000Z'),
              resolvedAt: new Date('2026-12-05T00:00:00.000Z'),
              updatedAt: new Date('2026-12-05T00:00:00.000Z'),
            },
          ]),
      },
    };
    const service = new OperationsService(
      prisma as never,
      { current: () => context } as never,
      { can: jest.fn().mockResolvedValue(true) } as never,
    );

    const summary = await service.complaintWorkspaceSummary(
      'property-a',
      'owner-a',
    );

    expect(summary).toMatchObject({
      total: 10,
      open: 2,
      inProgress: 3,
      resolved: 4,
      overdue: 1,
      slaHours: 48,
      categories: [
        { category: 'Maintenance', count: 6 },
        { category: 'Other', count: 4 },
      ],
      resolution: {
        resolvedCount: 2,
        onTimeCount: 1,
        onTimePercent: 50,
        averageResolutionHours: 60,
        breaches: 2,
      },
    });
    expect(summary.trend).toHaveLength(6);
  });

  it('allocates a per-organization ticket number and creates the initial message transactionally', async () => {
    const complaint = {
      id: 'complaint-a',
      organizationId: 'org-a',
      propertyId: 'property-a',
      ticketNumber: 7,
      subject: 'Water leak',
      description: 'Water is leaking in the bathroom.',
      category: 'Maintenance',
      priority: 'HIGH',
      status: 'OPEN',
      messages: [],
    };
    const transaction = {
      organization: {
        update: jest.fn().mockResolvedValue({ nextComplaintTicketNumber: 8 }),
      },
      complaint: {
        create: jest.fn().mockResolvedValue(complaint),
        findFirstOrThrow: jest.fn().mockResolvedValue(complaint),
      },
      complaintMessage: { create: jest.fn().mockResolvedValue({}) },
      auditEvent: { create: jest.fn().mockResolvedValue({}) },
    };
    const prisma = {
      property: {
        findFirst: jest.fn().mockResolvedValue({ id: 'property-a' }),
      },
      $transaction: jest.fn(
        (callback: (tx: typeof transaction) => Promise<unknown>) =>
          callback(transaction),
      ),
    };
    const service = new OperationsService(
      prisma as never,
      { current: () => context } as never,
      { can: jest.fn().mockResolvedValue(true) } as never,
    );

    await expect(
      service.createComplaint(
        'property-a',
        {
          subject: 'Water leak',
          description: 'Water is leaking in the bathroom.',
          category: 'Maintenance',
          priority: 'HIGH',
        },
        'owner-a',
      ),
    ).resolves.toMatchObject({ ticketNumber: 7 });

    expect(transaction.complaint.create).toHaveBeenCalledWith(
      expect.objectContaining({
        data: expect.objectContaining({
          ticketNumber: 7,
          priority: 'HIGH',
          category: 'Maintenance',
        }),
      }),
    );
    expect(transaction.complaintMessage.create).toHaveBeenCalledWith({
      data: {
        organizationId: 'org-a',
        complaintId: 'complaint-a',
        createdByUserId: 'owner-a',
        body: 'Water is leaking in the bathroom.',
      },
    });
    expect(transaction.auditEvent.create).toHaveBeenCalled();
  });

  it('rejects assignments to staff without complaint permission on the property', async () => {
    const transaction = {
      complaint: {
        findFirst: jest.fn().mockResolvedValue({
          id: 'complaint-a',
          status: 'OPEN',
          priority: 'MEDIUM',
          assigneeUserId: null,
        }),
        updateMany: jest.fn(),
      },
    };
    const prisma = {
      property: {
        findFirst: jest.fn().mockResolvedValue({ id: 'property-a' }),
      },
      userMembership: { findFirst: jest.fn().mockResolvedValue(null) },
      $transaction: jest.fn(
        (callback: (tx: typeof transaction) => Promise<unknown>) =>
          callback(transaction),
      ),
    };
    const service = new OperationsService(
      prisma as never,
      { current: () => context } as never,
      { can: jest.fn().mockResolvedValue(true) } as never,
    );

    await expect(
      service.updateComplaint(
        'property-a',
        'complaint-a',
        { assigneeUserId: 'unassigned-user' },
        'owner-a',
      ),
    ).rejects.toMatchObject({ status: 404 });
    expect(transaction.complaint.updateMany).not.toHaveBeenCalled();
  });
});
