import { PrismaService } from '../prisma/prisma.service';
import { TenantContextService, TenantContextValue } from '../tenant/tenant-context.service';
import { DEFAULT_ROLE_PERMISSIONS } from './permission-catalog';
import { PolicyService } from './policy.service';

describe('PolicyService', () => {
  it('restricts property-scoped permissions to assigned properties', async () => {
    const prisma = {
      user: {
        findFirst: jest.fn().mockResolvedValue({ isSuperAdmin: false }),
      },
      rolePermission: {
        findFirst: jest.fn().mockResolvedValue({ roleId: 'role-a' }),
      },
      property: {
        findFirst: jest.fn(({ where }: { where: { id: string } }) =>
          where.id === 'property-a' ? { id: 'property-a' } : null,
        ),
      },
    } as unknown as PrismaService;
    const service = new PolicyService(prisma, new TenantContextService());
    const tenant: TenantContextValue = {
      userId: 'user-a',
      membershipId: 'membership-a',
      roleId: 'role-a',
      organizationId: 'org-a',
      roleKey: 'manager',
      propertyIds: ['property-a'],
    };

    await expect(
      service.can('user-a', 'tenant.read', {
        propertyId: 'property-a',
        tenantContext: tenant,
      }),
    ).resolves.toBe(true);
    await expect(
      service.can('user-a', 'tenant.read', {
        propertyId: 'property-b',
        tenantContext: tenant,
      }),
    ).resolves.toBe(false);
  });

  it('limits residents to their own records and super admins to platform permissions', async () => {
    const prisma = {
      user: {
        findFirst: jest
          .fn()
          .mockResolvedValueOnce({ isSuperAdmin: false })
          .mockResolvedValueOnce({ isSuperAdmin: false })
          .mockResolvedValueOnce({ isSuperAdmin: true })
          .mockResolvedValueOnce({ isSuperAdmin: true }),
      },
      rolePermission: {
        findFirst: jest.fn().mockResolvedValue({ roleId: 'role-a' }),
      },
      property: {
        findFirst: jest.fn().mockResolvedValue({ id: 'property-a' }),
      },
    } as unknown as PrismaService;
    const service = new PolicyService(prisma, new TenantContextService());
    const resident: TenantContextValue = {
      userId: 'resident-a',
      membershipId: 'membership-a',
      roleId: 'role-a',
      organizationId: 'org-a',
      roleKey: 'resident',
      propertyIds: [],
    };

    await expect(
      service.can('resident-a', 'invoice.read', {
        propertyId: 'property-a',
        tenantContext: resident,
        recordState: { ownerUserId: 'resident-a' },
      }),
    ).resolves.toBe(true);
    await expect(
      service.can('resident-a', 'invoice.read', {
        propertyId: 'property-a',
        tenantContext: resident,
        recordState: { ownerUserId: 'resident-b' },
      }),
    ).resolves.toBe(false);
    await expect(service.can('admin-a', 'payment.refund')).resolves.toBe(false);
    await expect(service.can('admin-a', 'plan.manage')).resolves.toBe(true);
  });

  it('seeds role permissions in line with the role summaries', () => {
    expect(DEFAULT_ROLE_PERMISSIONS.manager).toContain('invoice.summary.read');
    expect(DEFAULT_ROLE_PERMISSIONS.manager).toContain('notice.read');
    expect(DEFAULT_ROLE_PERMISSIONS.manager).toContain('intake.read');
    expect(DEFAULT_ROLE_PERMISSIONS.manager).toContain('intake.review');
    expect(DEFAULT_ROLE_PERMISSIONS.manager).not.toContain('invoice.manage');
    expect(DEFAULT_ROLE_PERMISSIONS.manager).not.toContain('property.manage');
    expect(DEFAULT_ROLE_PERMISSIONS.owner_admin).toContain('intake.review');
    expect(DEFAULT_ROLE_PERMISSIONS.ops).toContain('notice.read');
    expect(DEFAULT_ROLE_PERMISSIONS.ops).not.toContain('property.manage');
    expect(DEFAULT_ROLE_PERMISSIONS.resident).not.toContain('complaint.manage');
    expect(DEFAULT_ROLE_PERMISSIONS.super_admin).not.toContain('payment.refund');
  });
});
