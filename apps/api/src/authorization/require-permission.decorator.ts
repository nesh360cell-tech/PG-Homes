import { applyDecorators, SetMetadata, UseGuards } from '@nestjs/common';
import { PermissionKey, SENSITIVE_PERMISSIONS } from './permission-catalog';
import { PermissionGuard } from './permission.guard';
import { SessionAuthGuard } from '../auth/session-auth.guard';

export const REQUIRE_PERMISSION_METADATA = 'require-permission';

export interface RequirePermissionOptions {
  propertyIdSource?: 'params' | 'body' | 'query';
  propertyIdKey?: string;
  entityType?: string;
  entityIdSource?: 'params' | 'body';
  entityIdParam?: string;
  auditAction?: string;
  reasonField?: string;
  sensitive?: boolean;
  allowAnonymous?: boolean;
}

export interface PermissionRequirement {
  permission: PermissionKey;
  options: RequirePermissionOptions;
  sensitive: boolean;
}

export function RequirePermission(
  permission: PermissionKey,
  options: RequirePermissionOptions = {},
): MethodDecorator & ClassDecorator {
  const sensitive = options.sensitive ?? SENSITIVE_PERMISSIONS.has(permission);
  const requirement: PermissionRequirement = {
    permission,
    options,
    sensitive,
  };
  const guards = options.allowAnonymous
    ? [PermissionGuard]
    : [SessionAuthGuard, PermissionGuard];

  return applyDecorators(
    SetMetadata(REQUIRE_PERMISSION_METADATA, requirement),
    UseGuards(...guards),
  );
}
