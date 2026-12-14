import { AuditEventsService } from './audit-events.service';
import { AuditEventsQueryDto } from './dto/audit-events-query.dto';
import { PolicyService } from '../authorization/policy.service';
import { PrismaService } from '../prisma/prisma.service';
import {
  TenantContextService,
  TenantContextValue,
} from '../tenant/tenant-context.service';

describe('AuditEventsService', () => {
  const context: TenantContextValue = {
    userId: 'owner-a',
    membershipId: 'membership-a',
    roleId: 'role-a',
    organizationId: 'org-a',
    roleKey: 'owner_admin',
    propertyIds: [],
  };

  function createService() {
    const auditEvent = {
      count: jest.fn().mockResolvedValue(2),
      findMany: jest.fn(),
    };
    const property = {
      findMany: jest.fn().mockResolvedValue([
        { id: 'property-a', name: 'North House' },
      ]),
    };
    const prisma = { auditEvent, property } as unknown as PrismaService;
    const tenantContext = {
      current: jest.fn().mockReturnValue(context),
    } as unknown as TenantContextService;
    const policy = {
      can: jest.fn().mockResolvedValue(true),
    } as unknown as PolicyService;
    return {
      service: new AuditEventsService(prisma, tenantContext, policy),
      auditEvent,
      property,
    };
  }

  it('returns scoped summary counts and available filter options', async () => {
    const { service, auditEvent } = createService();
    auditEvent.findMany.mockImplementation((args) => {
      if (args.distinct?.includes('actorUserId')) {
        return Promise.resolve([
          { actorUserId: 'owner-a', actor: { name: 'Owner' } },
          { actorUserId: 'manager-a', actor: { name: 'Manager' } },
        ]);
      }
      if (args.distinct?.includes('action')) {
        return Promise.resolve([{ action: 'payment.recorded' }]);
      }
      return Promise.resolve([{ entityType: 'Payment' }]);
    });

    await expect(
      service.summary('owner-a', new AuditEventsQueryDto()),
    ).resolves.toEqual({
      totalActivities: 2,
      uniqueUsers: 2,
      successful: 2,
      failed: 0,
      filters: {
        users: [
          { id: 'owner-a', name: 'Owner' },
          { id: 'manager-a', name: 'Manager' },
        ],
        actions: ['payment.recorded'],
        modules: ['Payment'],
        properties: [{ id: 'property-a', name: 'North House' }],
      },
    });
    expect(auditEvent.count).toHaveBeenCalledWith({
      where: { organizationId: 'org-a' },
    });
  });

  it('returns only successful activity and masks metadata fields', async () => {
    const { service, auditEvent } = createService();
    auditEvent.findMany.mockResolvedValue([
      {
        id: 'event-a',
        organizationId: 'org-a',
        propertyId: 'property-a',
        property: { id: 'property-a', name: 'North House' },
        actorUserId: 'owner-a',
        actor: { name: 'Owner' },
        action: 'payment.recorded',
        entityType: 'Payment',
        entityId: 'payment-a',
        reason: null,
        metadata: { ip: '192.0.2.10', email: 'private@example.test' },
        createdAt: new Date('2026-12-01T10:00:00.000Z'),
      },
    ]);

    const result = await service.list('owner-a', new AuditEventsQueryDto());

    expect(result.data).toMatchObject([
      {
        actor: { name: 'Owner' },
        property: { name: 'North House' },
        status: 'SUCCESS',
        metadata: { ip: '192.0.2.10', email: '[REDACTED]' },
      },
    ]);
  });

  it('returns no failed rows because failures are not audit-logged', async () => {
    const { service, auditEvent } = createService();
    const query = Object.assign(new AuditEventsQueryDto(), {
      status: 'FAILED' as const,
    });

    await expect(service.list('owner-a', query)).resolves.toMatchObject({
      data: [],
      total: 0,
      totalPages: 0,
    });
    expect(auditEvent.findMany).not.toHaveBeenCalled();
    expect(auditEvent.count).not.toHaveBeenCalled();
  });

  it('limits managers to assigned property ids even with a requested property filter', async () => {
    const { auditEvent } = createService();
    const managerContext = {
      ...context,
      userId: 'manager-a',
      roleKey: 'manager',
      propertyIds: ['property-a'],
    };
    const managerService = new AuditEventsService(
      { auditEvent, property: { findMany: jest.fn() } } as unknown as PrismaService,
      { current: () => managerContext } as unknown as TenantContextService,
      { can: jest.fn().mockResolvedValue(true) } as unknown as PolicyService,
    );
    auditEvent.findMany.mockResolvedValue([]);

    await managerService.list(
      'manager-a',
      Object.assign(new AuditEventsQueryDto(), { propertyId: 'other-property' }),
    );

    expect(auditEvent.findMany).toHaveBeenCalledWith(
      expect.objectContaining({
        where: {
          organizationId: 'org-a',
          propertyId: { in: [] },
        },
      }),
    );
  });
});
