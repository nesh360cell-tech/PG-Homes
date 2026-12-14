import 'reflect-metadata';
import { StaffService } from './staff.service';
import { PrismaService } from '../prisma/prisma.service';
import { RedisService } from '../redis/redis.service';
import { EmailVerificationService } from '../auth/email-verification.service';
import { TenantContextService } from '../tenant/tenant-context.service';
import { PolicyService } from '../authorization/policy.service';
import { InviteStaffDto } from './dto/staff.dto';

describe('StaffService', () => {
  const tenant = {
    userId: 'owner-a',
    membershipId: 'membership-owner',
    roleId: 'role-owner',
    organizationId: 'org-a',
    roleKey: 'owner_admin',
    propertyIds: [],
  };

  it('lists assignable roles from system and current-organization roles', async () => {
    const prisma = {
      role: {
        findMany: jest.fn().mockResolvedValue([
          { id: 'manager-role', key: 'manager', name: 'Manager' },
        ]),
      },
    };
    const policy = { can: jest.fn().mockResolvedValue(true) };
    const service = new StaffService(
      prisma as unknown as PrismaService,
      {} as RedisService,
      {} as EmailVerificationService,
      { current: () => tenant } as unknown as TenantContextService,
      policy as unknown as PolicyService,
    );

    await expect(service.listAssignableRoles('owner-a')).resolves.toEqual({
      data: [{ id: 'manager-role', key: 'manager', name: 'Manager' }],
    });
    expect(prisma.role.findMany).toHaveBeenCalledWith(
      expect.objectContaining({
        where: {
          OR: [{ organizationId: null }, { organizationId: 'org-a' }],
          key: { notIn: ['super_admin', 'public', 'resident'] },
        },
      }),
    );
    expect(policy.can).toHaveBeenCalledWith(
      'owner-a',
      'role.grant',
      expect.objectContaining({ tenantContext: tenant }),
    );
  });

  it('creates tenant-owned roles with the selected permissions in one transaction', async () => {
    const transaction = {
      role: {
        create: jest.fn().mockResolvedValue({ id: 'role-custom' }),
        findFirstOrThrow: jest.fn().mockResolvedValue({
          id: 'role-custom',
          key: 'front-desk',
          name: 'Front Desk',
          isSystem: false,
          permissions: [{ permission: { key: 'tenant.read' } }],
        }),
      },
      rolePermission: {
        createMany: jest.fn().mockResolvedValue({ count: 1 }),
      },
    };
    const prisma = {
      permission: {
        findMany: jest.fn().mockResolvedValue([
          { id: 'permission-tenant-read', key: 'tenant.read' },
        ]),
      },
      $transaction: jest.fn(
        (operation: (tx: typeof transaction) => Promise<unknown>) =>
          operation(transaction),
      ),
    };
    const policy = { can: jest.fn().mockResolvedValue(true) };
    const service = new StaffService(
      prisma as unknown as PrismaService,
      {} as RedisService,
      {} as EmailVerificationService,
      { current: () => tenant } as unknown as TenantContextService,
      policy as unknown as PolicyService,
    );

    await expect(
      service.createRole(
        {
          name: 'Front Desk',
          permissions: ['tenant.read'],
          reason: 'Create a front desk role',
        },
        'owner-a',
      ),
    ).resolves.toMatchObject({
      id: 'role-custom',
      name: 'Front Desk',
      permissions: [{ permission: { key: 'tenant.read' } }],
    });
    expect(transaction.role.create).toHaveBeenCalledWith(
      expect.objectContaining({
        data: {
          organizationId: 'org-a',
          key: 'front-desk',
          name: 'Front Desk',
          isSystem: false,
        },
      }),
    );
    expect(transaction.rolePermission.createMany).toHaveBeenCalledWith({
      data: [
        {
          organizationId: 'org-a',
          roleId: 'role-custom',
          permissionId: 'permission-tenant-read',
        },
      ],
    });
    expect(prisma.$transaction).toHaveBeenCalledTimes(1);
  });

  it('refuses to grant a permission the actor does not hold', async () => {
    const prisma = {
      permission: { findMany: jest.fn() },
      $transaction: jest.fn(),
    };
    const policy = { can: jest.fn().mockResolvedValue(false) };
    const service = new StaffService(
      prisma as unknown as PrismaService,
      {} as RedisService,
      {} as EmailVerificationService,
      { current: () => tenant } as unknown as TenantContextService,
      policy as unknown as PolicyService,
    );

    await expect(
      service.createRole(
        {
          name: 'Finance Helper',
          permissions: ['payment.refund'],
          reason: 'Create a finance role',
        },
        'owner-a',
      ),
    ).rejects.toMatchObject({
      status: 403,
      message: expect.stringContaining(
        'Cannot grant permission(s) the actor does not hold: payment.refund',
      ),
    });
    expect(prisma.permission.findMany).not.toHaveBeenCalled();
    expect(prisma.$transaction).not.toHaveBeenCalled();
  });

  it('lists the permission catalog from persisted permissions', async () => {
    const prisma = {
      permission: {
        findMany: jest.fn().mockResolvedValue([
          { key: 'tenant.read', description: 'Read tenants' },
        ]),
      },
    };
    const service = new StaffService(
      prisma as unknown as PrismaService,
      {} as RedisService,
      {} as EmailVerificationService,
      { current: () => tenant } as unknown as TenantContextService,
      {} as PolicyService,
    );

    await expect(service.listPermissions()).resolves.toEqual({
      data: [{ key: 'tenant.read', description: 'Read tenants' }],
    });
  });

  it('creates a short-lived invitation scoped to the session organization', async () => {
    const redis = {
      incrementWithExpiry: jest.fn().mockResolvedValue(1),
      set: jest.fn().mockResolvedValue(undefined),
      delete: jest.fn().mockResolvedValue(undefined),
    };
    const prisma = {
      role: { findFirst: jest.fn().mockResolvedValue({ id: 'role-manager' }) },
      property: {
        findMany: jest.fn().mockResolvedValue([{ id: 'property-a' }]),
      },
      user: { findUnique: jest.fn().mockResolvedValue(null) },
    };
    const email = { sendStaffInvitation: jest.fn().mockResolvedValue(undefined) };
    const policy = { can: jest.fn().mockResolvedValue(true) };
    const service = new StaffService(
      prisma as unknown as PrismaService,
      redis as unknown as RedisService,
      email as unknown as EmailVerificationService,
      { current: () => tenant } as unknown as TenantContextService,
      policy as unknown as PolicyService,
    );
    const input = {
      email: ' new.staff@example.com ',
      name: ' New Staff ',
      roleId: 'role-manager',
      propertyIds: ['property-a'],
      reason: 'Opening a new property',
    } as InviteStaffDto;

    const invitation = await service.invite(input, 'owner-a');

    expect(invitation.email).toBe('new.staff@example.com');
    expect(invitation.expiresAt.getTime()).toBeGreaterThan(Date.now());
    expect(redis.set).toHaveBeenCalledWith(
      expect.stringMatching(/^staff:invite:/),
      expect.any(String),
      24 * 60 * 60,
    );
    const payload = JSON.parse(redis.set.mock.calls[0][1] as string);
    expect(payload).toMatchObject({
      organizationId: 'org-a',
      invitedByUserId: 'owner-a',
      email: 'new.staff@example.com',
      roleId: 'role-manager',
      propertyIds: ['property-a'],
    });
    expect(email.sendStaffInvitation).toHaveBeenCalledWith(
      'new.staff@example.com',
      expect.any(String),
    );
    expect(policy.can).toHaveBeenCalledWith(
      'owner-a',
      'staff.manage',
      expect.objectContaining({
        tenantContext: tenant,
        propertyId: 'property-a',
      }),
    );
  });

  it('hides properties the inviter cannot manage', async () => {
    const prisma = {
      role: { findFirst: jest.fn() },
    };
    const service = new StaffService(
      prisma as unknown as PrismaService,
      {} as RedisService,
      {} as EmailVerificationService,
      { current: () => tenant } as unknown as TenantContextService,
      { can: jest.fn().mockResolvedValue(false) } as unknown as PolicyService,
    );

    await expect(
      service.invite(
        {
          email: 'staff@example.com',
          name: 'Staff',
          roleId: 'role-manager',
          propertyIds: ['property-outside-scope'],
          reason: 'Staffing',
        } as InviteStaffDto,
        'owner-a',
      ),
    ).rejects.toMatchObject({ status: 404 });
    expect(prisma.role.findFirst).not.toHaveBeenCalled();
  });

  it('updates role and property assignments in one transaction', async () => {
    const transaction = {
      userMembership: {
        updateMany: jest.fn().mockResolvedValue({ count: 1 }),
        findFirstOrThrow: jest.fn().mockResolvedValue({
          id: 'membership-staff',
          role: { id: 'role-manager', key: 'manager', name: 'Manager' },
          user: {
            id: 'staff-a',
            email: 'staff@example.com',
            name: 'Staff',
            isActive: true,
          },
          assignments: [{ propertyId: 'property-b' }],
        }),
      },
      propertyAssignment: {
        deleteMany: jest.fn().mockResolvedValue({ count: 1 }),
        createMany: jest.fn().mockResolvedValue({ count: 1 }),
      },
    };
    const prisma = {
      userMembership: {
        findFirst: jest.fn().mockResolvedValue({
          id: 'membership-staff',
          userId: 'staff-a',
          roleId: 'role-ops',
          assignments: [{ propertyId: 'property-a' }],
        }),
      },
      property: {
        findMany: jest.fn().mockResolvedValue([{ id: 'property-b' }]),
      },
      role: { findFirst: jest.fn().mockResolvedValue({ id: 'role-manager' }) },
      $transaction: jest.fn(
        (operation: (tx: typeof transaction) => Promise<unknown>) =>
          operation(transaction),
      ),
    };
    const service = new StaffService(
      prisma as unknown as PrismaService,
      {} as RedisService,
      {} as EmailVerificationService,
      { current: () => tenant } as unknown as TenantContextService,
      { can: jest.fn().mockResolvedValue(true) } as unknown as PolicyService,
    );

    await expect(
      service.updateMembership(
        'membership-staff',
        {
          roleId: 'role-manager',
          propertyIds: ['property-b'],
          reason: 'Moving staff scope',
        },
        'owner-a',
      ),
    ).resolves.toMatchObject({
      id: 'membership-staff',
      role: { key: 'manager' },
      assignments: [{ propertyId: 'property-b' }],
    });
    expect(transaction.userMembership.updateMany).toHaveBeenCalledWith(
      expect.objectContaining({
        where: {
          id: 'membership-staff',
          organizationId: 'org-a',
          isActive: true,
        },
        data: { roleId: 'role-manager' },
      }),
    );
    expect(transaction.propertyAssignment.deleteMany).toHaveBeenCalledWith({
      where: { organizationId: 'org-a', membershipId: 'membership-staff' },
    });
    expect(transaction.propertyAssignment.createMany).toHaveBeenCalledWith({
      data: [
        {
          organizationId: 'org-a',
          propertyId: 'property-b',
          membershipId: 'membership-staff',
          userId: 'staff-a',
        },
      ],
    });
  });

  it('accepts a new-staff invitation transactionally and records the acceptance', async () => {
    const invitation = {
      organizationId: 'org-a',
      invitedByUserId: 'owner-a',
      email: 'new.staff@example.com',
      name: 'New Staff',
      roleId: 'role-manager',
      propertyIds: ['property-a'],
      existingUserId: null,
    };
    const transaction = {
      organization: {
        findFirst: jest.fn().mockResolvedValue({ id: 'org-a' }),
      },
      role: { findFirst: jest.fn().mockResolvedValue({ id: 'role-manager' }) },
      property: {
        findMany: jest.fn().mockResolvedValue([{ id: 'property-a' }]),
      },
      user: {
        findUnique: jest.fn().mockResolvedValue(null),
        create: jest.fn().mockResolvedValue({ id: 'user-new' }),
      },
      userMembership: {
        create: jest.fn().mockResolvedValue({ id: 'membership-new' }),
      },
      propertyAssignment: { createMany: jest.fn().mockResolvedValue({ count: 1 }) },
      auditEvent: { create: jest.fn().mockResolvedValue({}) },
    };
    const prisma = {
      $transaction: jest.fn(
        (operation: (tx: typeof transaction) => Promise<unknown>) =>
          operation(transaction),
      ),
    };
    const stored = JSON.stringify(invitation);
    const redis = {
      get: jest.fn().mockResolvedValue(stored),
      consume: jest.fn().mockResolvedValue(stored),
    };
    const service = new StaffService(
      prisma as unknown as PrismaService,
      redis as unknown as RedisService,
      {} as EmailVerificationService,
      {} as TenantContextService,
      {} as PolicyService,
    );

    await expect(
      service.acceptInvitation({
        token: 't'.repeat(43),
        password: 'a-strong-password-123',
      }),
    ).resolves.toEqual({
      message: 'Invitation accepted',
      membershipId: 'membership-new',
    });
    expect(prisma.$transaction).toHaveBeenCalledTimes(1);
    expect(transaction.userMembership.create).toHaveBeenCalledWith({
      data: {
        organizationId: 'org-a',
        userId: 'user-new',
        roleId: 'role-manager',
      },
    });
    expect(transaction.propertyAssignment.createMany).toHaveBeenCalledWith({
      data: [
        {
          organizationId: 'org-a',
          propertyId: 'property-a',
          membershipId: 'membership-new',
          userId: 'user-new',
        },
      ],
    });
    expect(transaction.auditEvent.create).toHaveBeenCalledWith(
      expect.objectContaining({
        data: expect.objectContaining({
          organizationId: 'org-a',
          actorUserId: 'user-new',
          action: 'staff.invitation.accepted',
          entityId: 'membership-new',
        }),
      }),
    );
  });
});
