import { HttpStatus, Injectable } from '@nestjs/common';
import { AppErrorCode } from '../common/app-error-codes';
import { AppException } from '../common/app-exception';
import { PolicyService } from '../authorization/policy.service';
import { PrismaService } from '../prisma/prisma.service';
import { TenantContextService } from '../tenant/tenant-context.service';
import { UpdatePropertyLinksDto } from './dto/property.dto';

@Injectable()
export class PropertyLinksService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly tenantContext: TenantContextService,
    private readonly policy: PolicyService,
  ) {}

  async update(
    propertyId: string,
    input: UpdatePropertyLinksDto,
    actorUserId: string,
  ) {
    const context = this.tenantContext.current();
    if (!context || context.userId !== actorUserId) {
      throw new AppException(
        HttpStatus.FORBIDDEN,
        AppErrorCode.FORBIDDEN,
        'An organization session is required',
      );
    }
    if (
      !(await this.policy.can(actorUserId, 'property.manage', {
        propertyId,
        tenantContext: context,
      }))
    ) {
      throw this.notFound();
    }

    const data = {
      ...(input.googleSheetUrl !== undefined
        ? {
            googleSheetUrl: input.googleSheetUrl,
            intakeLastSyncAt: null,
            intakeLastSyncRowCount: 0,
            intakeLastSyncError: null,
          }
        : {}),
      ...(input.googleFormUrl !== undefined
        ? { googleFormUrl: input.googleFormUrl }
        : {}),
      ...(input.notificationEmail !== undefined
        ? { notificationEmail: input.notificationEmail }
        : {}),
    };
    if (Object.keys(data).length === 0) {
      throw new AppException(
        HttpStatus.BAD_REQUEST,
        AppErrorCode.EMPTY_UPDATE,
        'At least one link must be provided',
      );
    }

    return this.prisma.$transaction(async (transaction) => {
      const property = await transaction.property.findFirst({
        where: { id: propertyId, organizationId: context.organizationId },
        select: { id: true },
      });
      if (!property) throw this.notFound();

      const result = await transaction.property.updateMany({
        where: { id: propertyId, organizationId: context.organizationId },
        data,
      });
      if (result.count !== 1) throw this.notFound();

      await transaction.auditEvent.create({
        data: {
          organizationId: context.organizationId,
          propertyId,
          actorUserId,
          action: 'property.links.updated',
          entityType: 'Property',
          entityId: propertyId,
          metadata: { changedFields: Object.keys(data) },
        },
      });

      return transaction.property.findFirstOrThrow({
        where: { id: propertyId, organizationId: context.organizationId },
      });
    });
  }

  private notFound(): AppException {
    return new AppException(
      HttpStatus.NOT_FOUND,
      AppErrorCode.NOT_FOUND,
      'Resource not found',
    );
  }
}
