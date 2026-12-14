import 'reflect-metadata';
import { AuthService } from './auth.service';
import { PrismaService } from '../prisma/prisma.service';
import { RedisService } from '../redis/redis.service';
import { EmailVerificationService } from './email-verification.service';
import { TenantContextValue } from '../tenant/tenant-context.service';

describe('AuthService.me', () => {
  const tenant: TenantContextValue = {
    userId: 'user-a',
    membershipId: 'membership-a',
    roleId: 'role-a',
    organizationId: 'org-a',
    roleKey: 'manager',
    propertyIds: ['property-b', 'property-a'],
  };

  it('returns the active role, effective grants, and property scope', async () => {
    const prisma = {
      user: {
        findFirst: jest.fn().mockResolvedValue({
          id: 'user-a',
          email: 'manager@example.com',
          name: 'Manager',
          isSuperAdmin: false,
        }),
      },
      userMembership: {
        findFirst: jest.fn().mockResolvedValue({
          id: 'membership-a',
          roleId: 'role-a',
          role: { id: 'role-a', key: 'manager', name: 'Manager' },
          assignments: [{ propertyId: 'property-b' }, { propertyId: 'property-a' }],
        }),
      },
      rolePermission: {
        findMany: jest.fn().mockResolvedValue([
          { permission: { key: 'tenant.read' } },
          { permission: { key: 'property.read' } },
          { permission: { key: 'tenant.read' } },
        ]),
      },
    } as unknown as PrismaService;
    const service = new AuthService(
      prisma,
      {} as RedisService,
      {} as never,
      {} as EmailVerificationService,
    );

    await expect(service.me('user-a', tenant)).resolves.toEqual({
      user: {
        id: 'user-a',
        email: 'manager@example.com',
        name: 'Manager',
      },
      role: { id: 'role-a', key: 'manager', name: 'Manager' },
      permissions: ['property.read', 'tenant.read'],
      organizationId: 'org-a',
      membershipId: 'membership-a',
      propertyIds: ['property-a', 'property-b'],
    });
  });

  it('returns platform permissions for a super admin without tenant scope', async () => {
    const prisma = {
      user: {
        findFirst: jest.fn().mockResolvedValue({
          id: 'admin-a',
          email: 'admin@example.com',
          name: 'Admin',
          isSuperAdmin: true,
        }),
      },
    } as unknown as PrismaService;
    const service = new AuthService(
      prisma,
      {} as RedisService,
      {} as never,
      {} as EmailVerificationService,
    );

    await expect(service.me('admin-a')).resolves.toMatchObject({
      role: { key: 'super_admin' },
      organizationId: null,
      membershipId: null,
      propertyIds: [],
      permissions: expect.arrayContaining(['plan.manage', 'support.manage']),
    });
  });
});
