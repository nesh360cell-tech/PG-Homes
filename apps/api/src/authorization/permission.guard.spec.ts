import { ExecutionContext } from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import { PermissionGuard } from './permission.guard';
import { PolicyService } from './policy.service';
import {
  PermissionRequirement,
  RequirePermission,
  REQUIRE_PERMISSION_METADATA,
} from './require-permission.decorator';

describe('PermissionGuard', () => {
  function createGuard(
    requirement: PermissionRequirement,
    can: jest.Mock,
    request: Record<string, unknown>,
  ): { guard: PermissionGuard; context: ExecutionContext } {
    const handler = () => undefined;
    const controller = class TestController {};
    Reflect.defineMetadata(REQUIRE_PERMISSION_METADATA, requirement, handler);

    const reflector = new Reflector();
    const guard = new PermissionGuard(
      reflector,
      { can } as unknown as PolicyService,
    );
    const context = {
      getHandler: () => handler,
      getClass: () => controller,
      switchToHttp: () => ({
        getRequest: () => request,
      }),
    } as unknown as ExecutionContext;
    return { guard, context };
  }

  it('returns 404 for a denied permission on an identified record', async () => {
    const requirement: PermissionRequirement = {
      permission: 'tenant.read',
      options: {},
      sensitive: false,
    };
    const { guard, context } = createGuard(
      requirement,
      jest.fn().mockResolvedValue(false),
      { authUserId: 'user-a', params: { id: 'tenant-from-another-org' } },
    );

    await expect(guard.canActivate(context)).rejects.toMatchObject({
      status: 404,
      response: { code: 'NOT_FOUND' },
    });
  });

  it('enforces assigned-property scope using the configured route parameter', async () => {
    const can = jest.fn().mockResolvedValue(false);
    const { guard, context } = createGuard(
      {
        permission: 'inventory.manage',
        options: { propertyIdSource: 'params', propertyIdKey: 'propertyId' },
        sensitive: false,
      },
      can,
      {
        authUserId: 'user-a',
        params: { propertyId: 'unassigned-property' },
      },
    );

    await expect(guard.canActivate(context)).rejects.toMatchObject({
      status: 404,
      response: { code: 'NOT_FOUND' },
    });

    expect(can).toHaveBeenCalledWith(
      'user-a',
      'inventory.manage',
      expect.objectContaining({ propertyId: 'unassigned-property' }),
    );
  });

  it('enforces allocation read scope from the list query', async () => {
    const can = jest.fn().mockResolvedValue(false);
    const { guard, context } = createGuard(
      {
        permission: 'allocation.read',
        options: { propertyIdSource: 'query' },
        sensitive: false,
      },
      can,
      {
        authUserId: 'user-a',
        query: { propertyId: 'unassigned-property' },
      },
    );

    await expect(guard.canActivate(context)).rejects.toMatchObject({
      status: 404,
      response: { code: 'NOT_FOUND' },
    });
    expect(can).toHaveBeenCalledWith(
      'user-a',
      'allocation.read',
      expect.objectContaining({ propertyId: 'unassigned-property' }),
    );
  });

  it('keeps role lookup permission-gated without treating the lookup as a grant', () => {
    class RoleLookupController {
      @RequirePermission('role.grant', { sensitive: false })
      listRoles(): void {}
    }

    const requirement = Reflect.getMetadata(
      REQUIRE_PERMISSION_METADATA,
      RoleLookupController.prototype.listRoles,
    ) as PermissionRequirement;

    expect(requirement.permission).toBe('role.grant');
    expect(requirement.sensitive).toBe(false);
  });

  it('requires a reason before allowing a sensitive action', async () => {
    const requirement: PermissionRequirement = {
      permission: 'payment.refund',
      options: {},
      sensitive: true,
    };
    const { guard, context } = createGuard(
      requirement,
      jest.fn().mockResolvedValue(true),
      {
        authUserId: 'user-a',
        params: { id: 'payment-a' },
        body: {},
        tenantContext: {
          userId: 'user-a',
          membershipId: 'membership-a',
          roleId: 'role-a',
          organizationId: 'org-a',
          roleKey: 'finance',
          propertyIds: ['property-a'],
        },
      },
    );

    await expect(guard.canActivate(context)).rejects.toMatchObject({
      status: 400,
      response: { code: 'REASON_REQUIRED' },
    });
  });
});
