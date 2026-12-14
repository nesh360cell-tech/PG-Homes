import {
  CanActivate,
  ExecutionContext,
  HttpStatus,
  Injectable,
} from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import { AppErrorCode } from '../common/app-error-codes';
import { AppException } from '../common/app-exception';
import { AuthenticatedRequest } from '../auth/authenticated-request';
import { PolicyService } from './policy.service';
import {
  PermissionRequirement,
  REQUIRE_PERMISSION_METADATA,
} from './require-permission.decorator';

@Injectable()
export class PermissionGuard implements CanActivate {
  constructor(
    private readonly reflector: Reflector,
    private readonly policy: PolicyService,
  ) {}

  async canActivate(executionContext: ExecutionContext): Promise<boolean> {
    const requirement = this.reflector.getAllAndOverride<PermissionRequirement>(
      REQUIRE_PERMISSION_METADATA,
      [executionContext.getHandler(), executionContext.getClass()],
    );
    if (!requirement) return true;

    const request = executionContext
      .switchToHttp()
      .getRequest<AuthenticatedRequest>();
    const userId = request.authUserId ?? null;
    const propertyId = this.getPropertyId(
      request,
      requirement.options.propertyIdSource,
      requirement.options.propertyIdKey ?? 'propertyId',
    );
    const allowed = await this.policy.can(userId, requirement.permission, {
      propertyId,
      recordState: request.policyRecordState,
      tenantContext: request.tenantContext,
    });
    if (!allowed) {
      const entityIdSource =
        requirement.options.entityIdSource ?? 'params';
      const entityIdParam = requirement.options.entityIdParam ?? 'id';
      const entityId = request[entityIdSource]?.[entityIdParam];
      const isRecordScoped =
        Boolean(propertyId) ||
        (typeof entityId === 'string' && Boolean(entityId.trim())) ||
        Object.keys(request.params ?? {}).length > 0 ||
        Boolean(request.policyRecordState);
      throw new AppException(
        isRecordScoped ? HttpStatus.NOT_FOUND : HttpStatus.FORBIDDEN,
        isRecordScoped ? AppErrorCode.NOT_FOUND : AppErrorCode.FORBIDDEN,
        isRecordScoped ? 'Resource not found' : 'Permission denied',
      );
    }

    if (requirement.sensitive) {
      const reasonField = requirement.options.reasonField ?? 'reason';
      const reason = request.body?.[reasonField];
      const entityIdSource = requirement.options.entityIdSource ?? 'params';
      const entityIdParam = requirement.options.entityIdParam ?? 'id';
      const entityId = request[entityIdSource]?.[entityIdParam];
      if (typeof entityId !== 'string' || !entityId.trim()) {
        throw new AppException(
          HttpStatus.BAD_REQUEST,
          AppErrorCode.AUDIT_ENTITY_REQUIRED,
          'A target record ID is required for this sensitive action',
        );
      }
      if (typeof reason !== 'string' || !reason.trim() || reason.length > 500) {
        throw new AppException(
          HttpStatus.BAD_REQUEST,
          AppErrorCode.REASON_REQUIRED,
          'A reason of at most 500 characters is required',
        );
      }
      if (!request.tenantContext) {
        throw new AppException(
          HttpStatus.FORBIDDEN,
          AppErrorCode.FORBIDDEN,
          'Sensitive tenant actions require an organization session',
        );
      }
    }
    return true;
  }

  private getPropertyId(
    request: AuthenticatedRequest,
    source: 'params' | 'body' | 'query' | undefined,
    key: string,
  ): string | undefined {
    if (!source) return undefined;
    const value = request[source]?.[key];
    return typeof value === 'string' ? value : undefined;
  }
}
