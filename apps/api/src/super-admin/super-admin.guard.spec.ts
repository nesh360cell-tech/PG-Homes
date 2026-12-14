import { ExecutionContext } from '@nestjs/common';
import { AppException } from '../common/app-exception';
import { SuperAdminGuard } from './super-admin.guard';

describe('SuperAdminGuard', () => {
  function executionContext(userId: string): ExecutionContext {
    return {
      switchToHttp: () => ({
        getRequest: () => ({ authUserId: userId }),
      }),
    } as ExecutionContext;
  }

  it('rejects users who are not flagged as super administrators', async () => {
    const prisma = {
      user: { findFirst: jest.fn().mockResolvedValue(null) },
    };
    const guard = new SuperAdminGuard(prisma as never);

    await expect(
      guard.canActivate(executionContext('tenant-user')),
    ).rejects.toBeInstanceOf(AppException);
    expect(prisma.user.findFirst).toHaveBeenCalledWith({
      where: {
        id: 'tenant-user',
        isActive: true,
        isSuperAdmin: true,
      },
      select: { id: true },
    });
  });

  it('allows active super administrators', async () => {
    const guard = new SuperAdminGuard({
      user: { findFirst: jest.fn().mockResolvedValue({ id: 'admin-user' }) },
    } as never);

    await expect(
      guard.canActivate(executionContext('admin-user')),
    ).resolves.toBe(true);
  });
});
