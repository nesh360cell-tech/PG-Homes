import { CallHandler, ExecutionContext } from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import { lastValueFrom, of } from 'rxjs';
import { PrismaService } from '../prisma/prisma.service';
import { AuditInterceptor } from './audit.interceptor';
import {
  PermissionRequirement,
  REQUIRE_PERMISSION_METADATA,
} from './require-permission.decorator';

describe('AuditInterceptor', () => {
  it('writes actor, reason, action, and target after a sensitive handler succeeds', async () => {
    const requirement: PermissionRequirement = {
      permission: 'payment.refund',
      options: { entityType: 'Payment', auditAction: 'payment.refund' },
      sensitive: true,
    };
    const handler = () => undefined;
    Reflect.defineMetadata(REQUIRE_PERMISSION_METADATA, requirement, handler);

    const request = {
      authUserId: 'user-a',
      method: 'POST',
      originalUrl: '/api/v1/payments/payment-a/refund',
      ip: '203.0.113.4',
      params: { id: 'payment-a' },
      body: { reason: 'Duplicate payment' },
      tenantContext: {
        userId: 'user-a',
        membershipId: 'membership-a',
        roleId: 'role-a',
        organizationId: 'org-a',
        roleKey: 'finance',
        propertyIds: ['property-a'],
      },
    };
    const context = {
      getHandler: () => handler,
      getClass: () => class TestController {},
      switchToHttp: () => ({ getRequest: () => request }),
    } as unknown as ExecutionContext;
    const createAudit = jest.fn().mockResolvedValue({});
    const prisma = {
      auditEvent: { create: createAudit },
    } as unknown as PrismaService;
    const interceptor = new AuditInterceptor(new Reflector(), prisma);
    const next: CallHandler = { handle: () => of({ id: 'refund-a' }) };

    await expect(
      lastValueFrom(interceptor.intercept(context, next)),
    ).resolves.toEqual({ id: 'refund-a' });
    expect(createAudit).toHaveBeenCalledWith({
      data: expect.objectContaining({
        organizationId: 'org-a',
        actorUserId: 'user-a',
        action: 'payment.refund',
        entityType: 'Payment',
        entityId: 'payment-a',
        reason: 'Duplicate payment',
        metadata: expect.objectContaining({ ip: '203.0.113.4' }),
      }),
    });
  });
});
