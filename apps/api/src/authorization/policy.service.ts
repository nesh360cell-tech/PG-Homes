import { Injectable } from '@nestjs/common';
import { PrismaService } from '../prisma/prisma.service';
import { TenantContextService, TenantContextValue } from '../tenant/tenant-context.service';
import {
  PERMISSION_CATALOG,
  PLATFORM_PERMISSION_SET,
  PermissionKey,
  PROPERTY_SCOPED_PERMISSIONS,
  PUBLIC_PERMISSION_SET,
} from './permission-catalog';

export interface PolicyRecordState {
  // Populate only from server-side record loading, never from request data.
  ownerUserId?: string;
  minimalTenantData?: boolean;
  published?: boolean;
  publicEnquiry?: boolean;
}

export interface PolicyOptions {
  propertyId?: string;
  recordState?: PolicyRecordState;
  tenantContext?: TenantContextValue;
}

@Injectable()
export class PolicyService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly tenantContext: TenantContextService,
  ) {}

  async can(
    user: string | null,
    permission: PermissionKey,
    options: PolicyOptions = {},
  ): Promise<boolean> {
    if (!PERMISSION_CATALOG.includes(permission)) return false;

    if (!user) {
      if (!PUBLIC_PERMISSION_SET.has(permission)) return false;
      return permission === 'property.listing.read'
        ? options.recordState?.published === true
        : permission === 'lead.create' &&
            options.recordState?.publicEnquiry === true;
    }

    const account = await this.prisma.user.findFirst({
      where: { id: user, isActive: true },
      select: { isSuperAdmin: true },
    });
    if (!account) return false;

    if (account.isSuperAdmin) {
      return PLATFORM_PERMISSION_SET.has(permission);
    }

    const tenant =
      options.tenantContext ?? this.tenantContext.current();
    if (!tenant || tenant.userId !== user) return false;

    const grant = await this.prisma.rolePermission.findFirst({
      where: {
        roleId: tenant.roleId,
        permission: { key: permission },
        OR: [
          { organizationId: tenant.organizationId },
          { organizationId: null },
        ],
      },
      select: { roleId: true },
    });
    if (!grant) return false;

    if (
      tenant.roleKey === 'resident' &&
      options.recordState?.ownerUserId !== user
    ) {
      return false;
    }
    if (
      tenant.roleKey === 'ops' &&
      permission === 'tenant.read' &&
      options.recordState?.minimalTenantData !== true
    ) {
      return false;
    }

    const requiresProperty =
      PROPERTY_SCOPED_PERMISSIONS.has(permission) || Boolean(options.propertyId);
    if (!requiresProperty) return true;
    if (!options.propertyId) return tenant.roleKey === 'owner_admin';

    const property = await this.prisma.property.findFirst({
      where: {
        id: options.propertyId,
        organizationId: tenant.organizationId,
      },
      select: { id: true },
    });
    if (!property) return false;

    if (tenant.roleKey === 'owner_admin') return true;
    if (tenant.roleKey === 'resident') return true;
    return tenant.propertyIds.includes(property.id);
  }
}
