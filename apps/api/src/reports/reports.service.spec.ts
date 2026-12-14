import { ReportsService } from './reports.service';

describe('ReportsService', () => {
  const context = {
    userId: 'manager-a',
    membershipId: 'membership-a',
    roleId: 'manager-role',
    organizationId: 'org-a',
    roleKey: 'manager',
    propertyIds: ['property-a'],
  };

  it('limits occupancy counts to assigned properties', async () => {
    const prisma = {
      property: {
        findMany: jest.fn().mockResolvedValue([
          { id: 'property-a', name: 'North House' },
        ]),
      },
      bed: { count: jest.fn().mockResolvedValue(10) },
      allocation: {
        findMany: jest.fn().mockResolvedValue([
          {
            bedId: 'bed-1',
            tenantId: 'tenant-1',
            startedAt: new Date('2024-01-01T00:00:00.000Z'),
            endedAt: null,
          },
          {
            bedId: 'bed-2',
            tenantId: 'tenant-2',
            startedAt: new Date('2024-01-01T00:00:00.000Z'),
            endedAt: null,
          },
          {
            bedId: 'bed-3',
            tenantId: 'tenant-3',
            startedAt: new Date('2024-01-01T00:00:00.000Z'),
            endedAt: null,
          },
          {
            bedId: 'bed-4',
            tenantId: 'tenant-3',
            startedAt: new Date('2024-01-01T00:00:00.000Z'),
            endedAt: null,
          },
        ]),
      },
      tenant: { count: jest.fn().mockResolvedValue(3) },
    };
    const service = new ReportsService(
      prisma as never,
      { current: () => context } as never,
      { can: jest.fn().mockResolvedValue(true) } as never,
    );

    await expect(service.occupancy('manager-a', {})).resolves.toMatchObject({
      data: [
        {
          propertyId: 'property-a',
          propertyName: 'North House',
          totalBeds: 10,
          activeTenants: 3,
          occupiedBeds: 4,
          vacantBeds: 6,
          occupancyPercent: 40,
          previousActiveTenants: 3,
          previousOccupancyPercent: 40,
        },
      ],
    });
    expect(prisma.property.findMany).toHaveBeenCalledWith(
      expect.objectContaining({
        where: {
          organizationId: 'org-a',
          isActive: true,
          id: { in: ['property-a'] },
        },
      }),
    );
    expect(prisma.allocation.findMany).toHaveBeenCalledWith(
      expect.objectContaining({
        where: expect.objectContaining({
          organizationId: 'org-a',
          status: { not: 'CANCELLED' },
          bed: {
            is: expect.objectContaining({
              room: expect.any(Object),
            }),
          },
        }),
      }),
    );
  });

  it('uses allocation start and end dates for historical month-end occupancy', async () => {
    const now = new Date();
    const prisma = {
      property: {
        findMany: jest.fn().mockResolvedValue([
          { id: 'property-a', name: 'North House', type: 'MENS_PG' },
        ]),
      },
      bed: { count: jest.fn().mockResolvedValue(2) },
      allocation: {
        findMany: jest.fn().mockResolvedValue([
          {
            bedId: 'bed-ended',
            tenantId: 'tenant-ended',
            startedAt: new Date(now.getTime() - 90 * 86400000),
            endedAt: new Date(now.getTime() - 40 * 86400000),
          },
          {
            bedId: 'bed-current',
            tenantId: 'tenant-current',
            startedAt: new Date(now.getTime() - 10 * 86400000),
            endedAt: null,
          },
        ]),
      },
    };
    const service = new ReportsService(
      prisma as never,
      { current: () => context } as never,
      { can: jest.fn().mockResolvedValue(true) } as never,
    );

    const result = await service.occupancy('manager-a', {});
    expect(result.data[0]).toMatchObject({
      occupiedBeds: 1,
      activeTenants: 1,
      occupancyPercent: 50,
      previousActiveTenants: 0,
      previousOccupancyPercent: 0,
    });
    expect(result.data[0].monthlyOccupancy).toHaveLength(6);
    expect(result.data[0].monthlyOccupancy.at(-1)).toMatchObject({
      occupiedBeds: 1,
      occupancyPercent: 50,
    });
  });

  it('returns not found for a property outside the tenant scope', async () => {
    const prisma = {
      property: { findMany: jest.fn().mockResolvedValue([]) },
    };
    const service = new ReportsService(
      prisma as never,
      { current: () => context } as never,
      { can: jest.fn().mockResolvedValue(true) } as never,
    );

    await expect(
      service.occupancy('manager-a', { propertyId: 'other-property' }),
    ).rejects.toThrow('Resource not found');
  });

  it('summarizes net paid, pending, and overdue paise per property', async () => {
    const prisma = {
      property: {
        findMany: jest.fn().mockResolvedValue([
          { id: 'property-a', name: 'North House' },
        ]),
      },
      allocation: {
        findMany: jest.fn().mockResolvedValue([{ id: 'allocation-a' }]),
      },
      invoice: {
        findMany: jest.fn().mockResolvedValue([
          {
            totalPaise: 10000n,
            status: 'OVERDUE',
            dueAt: new Date('2025-01-01T00:00:00.000Z'),
            issuedAt: new Date('2024-12-01T00:00:00.000Z'),
            ledgerEntries: [
              {
                type: 'PAYMENT',
                direction: 'IN',
                amountPaise: 10000n,
                createdAt: new Date('2025-01-02T00:00:00.000Z'),
              },
              {
                type: 'REFUND',
                direction: 'OUT',
                amountPaise: 2000n,
                createdAt: new Date('2025-01-03T00:00:00.000Z'),
              },
            ],
          },
          {
            totalPaise: 5000n,
            status: 'ISSUED',
            dueAt: new Date('2030-01-01T00:00:00.000Z'),
            issuedAt: new Date('2024-12-01T00:00:00.000Z'),
            ledgerEntries: [
              {
                type: 'ADJUSTMENT',
                direction: 'IN',
                amountPaise: 1000n,
                createdAt: new Date('2025-01-03T00:00:00.000Z'),
              },
            ],
          },
        ]),
      },
    };
    const service = new ReportsService(
      prisma as never,
      { current: () => context } as never,
      { can: jest.fn().mockResolvedValue(true) } as never,
    );

    const result = await service.collections('manager-a', {});
    expect(result).toMatchObject({
      data: [
        {
          propertyId: 'property-a',
          invoicedPaise: '15000',
          paidPaise: '8000',
          pendingPaise: '4000',
          overduePaise: '2000',
          pendingInvoiceCount: 1,
          overdueInvoiceCount: 1,
        },
      ],
    });
    expect(result.data[0].monthlyCollections).toHaveLength(6);
    expect(
      result.data[0].monthlyCollections.every(({ month }) =>
        /^\d{4}-\d{2}$/.test(month),
      ),
    ).toBe(true);
    expect(prisma.invoice.findMany).toHaveBeenCalledWith(
      expect.objectContaining({
        where: expect.objectContaining({
          organizationId: 'org-a',
          allocationId: { in: ['allocation-a'] },
        }),
      }),
    );
  });

  it('filters cash collections by ledger date and balances by invoice issue date', async () => {
    const prisma = {
      property: {
        findMany: jest.fn().mockResolvedValue([
          { id: 'property-a', name: 'North House' },
        ]),
      },
      allocation: {
        findMany: jest.fn().mockResolvedValue([{ id: 'allocation-a' }]),
      },
      invoice: {
        findMany: jest.fn().mockResolvedValue([
          {
            totalPaise: 10000n,
            status: 'ISSUED',
            dueAt: new Date('2099-03-20T00:00:00.000Z'),
            issuedAt: new Date('2025-03-01T00:00:00.000Z'),
            ledgerEntries: [
              {
                type: 'PAYMENT',
                direction: 'IN',
                amountPaise: 1000n,
                createdAt: new Date('2025-03-10T00:00:00.000Z'),
              },
              {
                type: 'REFUND',
                direction: 'OUT',
                amountPaise: 200n,
                createdAt: new Date('2025-03-15T00:00:00.000Z'),
              },
            ],
          },
          {
            totalPaise: 5000n,
            status: 'ISSUED',
            dueAt: new Date('2099-03-20T00:00:00.000Z'),
            issuedAt: new Date('2025-02-20T00:00:00.000Z'),
            ledgerEntries: [
              {
                type: 'PAYMENT',
                direction: 'IN',
                amountPaise: 3000n,
                createdAt: new Date('2025-03-06T00:00:00.000Z'),
              },
            ],
          },
          {
            totalPaise: 8000n,
            status: 'OVERDUE',
            dueAt: new Date('2025-03-20T00:00:00.000Z'),
            issuedAt: new Date('2025-03-01T00:00:00.000Z'),
            ledgerEntries: [],
          },
          {
            totalPaise: 4000n,
            status: 'ISSUED',
            dueAt: new Date('2099-04-20T00:00:00.000Z'),
            issuedAt: new Date('2025-04-01T00:00:00.000Z'),
            ledgerEntries: [],
          },
        ]),
      },
    };
    const service = new ReportsService(
      prisma as never,
      { current: () => context } as never,
      { can: jest.fn().mockResolvedValue(true) } as never,
    );

    await expect(
      service.collections('manager-a', {
        from: '2025-03-01',
        to: '2025-03-31',
      }),
    ).resolves.toMatchObject({
      data: [
        {
          paidPaise: '3800',
          invoicedPaise: '18000',
          pendingPaise: '9200',
          overduePaise: '8000',
          previousInvoicedPaise: '5000',
          previousPendingPaise: '5000',
        },
      ],
    });
  });

  it('regenerates a scoped financial CSV from the saved report parameters', async () => {
    const policy = { can: jest.fn().mockResolvedValue(true) };
    const reportRun = {
      findFirst: jest.fn().mockResolvedValue({
        id: 'run-a',
        organizationId: 'org-a',
        name: 'March Financials',
        type: 'FINANCIAL',
        propertyId: 'property-a',
        periodStart: new Date('2025-03-01T00:00:00.000Z'),
        periodEnd: new Date('2025-03-31T00:00:00.000Z'),
        parameters: { from: '2025-03-01', to: '2025-03-31' },
        generatedById: 'manager-a',
      }),
    };
    const prisma = {
      property: {
        findMany: jest.fn().mockResolvedValue([
          { id: 'property-a', name: 'North House', type: 'MENS_PG' },
        ]),
      },
      allocation: {
        findMany: jest.fn().mockResolvedValue([{ id: 'allocation-a' }]),
      },
      invoice: {
        findMany: jest.fn().mockResolvedValue([
          {
            totalPaise: 10000n,
            status: 'ISSUED',
            dueAt: new Date('2099-03-20T00:00:00.000Z'),
            issuedAt: new Date('2025-03-01T00:00:00.000Z'),
            ledgerEntries: [
              {
                type: 'PAYMENT',
                direction: 'IN',
                amountPaise: 3000n,
                createdAt: new Date('2025-03-10T00:00:00.000Z'),
              },
            ],
          },
        ]),
      },
      reportRun,
    };
    const service = new ReportsService(
      prisma as never,
      { current: () => context } as never,
      policy as never,
    );

    await expect(service.downloadRun('manager-a', 'run-a')).resolves.toEqual({
      fileName: 'March-Financials.csv',
      csv: [
        '"Property","Invoiced (INR)","Collected (INR)","Pending (INR)","Overdue (INR)"',
        '"North House","100.00","30.00","70.00","0.00"',
      ].join('\r\n'),
    });
    expect(prisma.invoice.findMany).toHaveBeenCalledWith(
      expect.objectContaining({
        where: expect.objectContaining({
          organizationId: 'org-a',
          allocationId: { in: ['allocation-a'] },
        }),
      }),
    );
    expect(policy.can).toHaveBeenCalledWith(
      'manager-a',
      'export.create',
      expect.objectContaining({ propertyId: 'property-a' }),
    );
  });

  it('requires export and report-read permissions before saving a run', async () => {
    const prisma = {
      property: {
        findMany: jest.fn().mockResolvedValue([
          { id: 'property-a', name: 'North House', type: 'MENS_PG' },
        ]),
      },
      reportRun: { create: jest.fn() },
    };
    const policy = {
      can: jest.fn(async (_user: string, permission: string) =>
        permission !== 'export.create',
      ),
    };
    const service = new ReportsService(
      prisma as never,
      { current: () => context } as never,
      policy as never,
    );

    await expect(
      service.createRun('manager-a', {
        name: 'Occupancy',
        type: 'OCCUPANCY',
        from: '2026-12-01',
        to: '2026-12-12',
      }),
    ).rejects.toThrow('Permission denied');
    expect(prisma.reportRun.create).not.toHaveBeenCalled();
  });

  it('stores generated report scope, filters, period, and actor', async () => {
    const reportRun = {
      create: jest.fn().mockResolvedValue({
        id: 'run-a',
        organizationId: 'org-a',
        propertyId: 'property-a',
        generatedById: 'manager-a',
      }),
    };
    const prisma = {
      property: {
        findMany: jest.fn().mockResolvedValue([
          { id: 'property-a', name: 'North House', type: 'MENS_PG' },
        ]),
      },
      reportRun,
    };
    const service = new ReportsService(
      prisma as never,
      { current: () => context } as never,
      { can: jest.fn().mockResolvedValue(true) } as never,
    );

    await service.createRun('manager-a', {
      name: '  Monthly Occupancy  ',
      type: 'OCCUPANCY',
      propertyId: 'property-a',
      propertyType: 'MENS_PG',
      from: '2026-12-01',
      to: '2026-12-12',
    });

    expect(reportRun.create).toHaveBeenCalledWith(
      expect.objectContaining({
        data: expect.objectContaining({
          organizationId: 'org-a',
          name: 'Monthly Occupancy',
          type: 'OCCUPANCY',
          propertyId: 'property-a',
          periodStart: new Date('2026-12-01'),
          periodEnd: new Date('2026-12-12'),
          parameters: {
            from: '2026-12-01',
            to: '2026-12-12',
            propertyType: 'MENS_PG',
          },
          generatedById: 'manager-a',
        }),
      }),
    );
    expect(
      prisma.property.findMany.mock.calls[0][0].where.organizationId,
    ).toBe('org-a');
  });
});
