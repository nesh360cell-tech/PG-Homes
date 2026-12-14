import 'reflect-metadata';
import { PolicyService } from '../authorization/policy.service';
import { PrismaService } from '../prisma/prisma.service';
import { TenantContextService } from '../tenant/tenant-context.service';
import { PropertyLinksService } from './property-links.service';

describe('PropertyLinksService', () => {
  it('updates links within the session organization and audits the change', async () => {
    const context = {
      userId: 'owner-a',
      membershipId: 'membership-a',
      roleId: 'role-owner',
      organizationId: 'org-a',
      roleKey: 'owner_admin',
      propertyIds: ['property-a'],
    };
    const transaction = {
      property: {
        findFirst: jest.fn().mockResolvedValue({ id: 'property-a' }),
        updateMany: jest.fn().mockResolvedValue({ count: 1 }),
        findFirstOrThrow: jest.fn().mockResolvedValue({
          id: 'property-a',
          googleSheetUrl: 'https://docs.google.com/spreadsheets/d/sheet-a',
        }),
      },
      auditEvent: { create: jest.fn().mockResolvedValue({}) },
    };
    const prisma = {
      $transaction: jest.fn(
        (operation: (tx: typeof transaction) => Promise<unknown>) =>
          operation(transaction),
      ),
    };
    const policy = { can: jest.fn().mockResolvedValue(true) };
    const service = new PropertyLinksService(
      prisma as unknown as PrismaService,
      { current: () => context } as unknown as TenantContextService,
      policy as unknown as PolicyService,
    );

    await expect(
      service.update(
        'property-a',
        {
          googleSheetUrl: 'https://docs.google.com/spreadsheets/d/sheet-a',
        },
        'owner-a',
      ),
    ).resolves.toMatchObject({ id: 'property-a' });
    expect(transaction.property.findFirst).toHaveBeenCalledWith(
      expect.objectContaining({
        where: { id: 'property-a', organizationId: 'org-a' },
      }),
    );
    expect(transaction.property.updateMany).toHaveBeenCalledWith(
      expect.objectContaining({
        where: { id: 'property-a', organizationId: 'org-a' },
      }),
    );
    expect(transaction.auditEvent.create).toHaveBeenCalledWith(
      expect.objectContaining({
        data: expect.objectContaining({
          organizationId: 'org-a',
          propertyId: 'property-a',
          actorUserId: 'owner-a',
          action: 'property.links.updated',
        }),
      }),
    );
  });
});
