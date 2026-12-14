import {
  CallHandler,
  ExecutionContext,
  Injectable,
  NestInterceptor,
} from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import { concatMap, Observable } from 'rxjs';
import { PrismaService } from '../prisma/prisma.service';
import { AuthenticatedRequest } from '../auth/authenticated-request';
import {
  PermissionRequirement,
  REQUIRE_PERMISSION_METADATA,
} from './require-permission.decorator';

@Injectable()
export class AuditInterceptor implements NestInterceptor {
  constructor(
    private readonly reflector: Reflector,
    private readonly prisma: PrismaService,
  ) {}

  intercept(
    executionContext: ExecutionContext,
    next: CallHandler,
  ): Observable<unknown> {
    const requirement = this.reflector.getAllAndOverride<PermissionRequirement>(
      REQUIRE_PERMISSION_METADATA,
      [executionContext.getHandler(), executionContext.getClass()],
    );
    if (!requirement?.sensitive) return next.handle();

    const request = executionContext
      .switchToHttp()
      .getRequest<AuthenticatedRequest>();
    let auditWritten = false;

    return next.handle().pipe(
      concatMap(async (result: unknown) => {
        if (auditWritten) return result;
        const tenant = request.tenantContext;
        const actorUserId = request.authUserId;
        if (!tenant || !actorUserId) {
          throw new Error('Sensitive action completed without tenant context');
        }

        const reasonField = requirement.options.reasonField ?? 'reason';
        const reason = request.body?.[reasonField];
        const entityIdParam = requirement.options.entityIdParam ?? 'id';
        const entityIdSource = requirement.options.entityIdSource ?? 'params';
        const resultId =
          typeof result === 'object' && result !== null && 'id' in result
            ? result.id
            : undefined;
        const entityId =
          request[entityIdSource]?.[entityIdParam] ??
          (typeof resultId === 'string' ? resultId : null);
        const source = requirement.options.propertyIdSource;
        const propertyIdValue = source
          ? request[source]?.[requirement.options.propertyIdKey ?? 'propertyId']
          : undefined;
        const permissionEntity =
          requirement.permission.split('.')[0] ?? 'Action';

        await this.prisma.auditEvent.create({
          data: {
            organizationId: tenant.organizationId,
            propertyId:
              typeof propertyIdValue === 'string' ? propertyIdValue : null,
            actorUserId,
            action: requirement.options.auditAction ?? requirement.permission,
            entityType:
              requirement.options.entityType ??
              `${permissionEntity[0]?.toUpperCase()}${permissionEntity.slice(1)}`,
            entityId,
            reason: typeof reason === 'string' ? reason.trim() : '',
            metadata: {
              method: request.method,
              path: request.path,
              ip: request.ip ?? null,
              propertyId:
                typeof propertyIdValue === 'string' ? propertyIdValue : null,
            },
          },
        });
        auditWritten = true;
        return result;
      }),
    );
  }
}
