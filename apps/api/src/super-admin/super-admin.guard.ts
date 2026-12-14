import {
  CanActivate,
  ExecutionContext,
  HttpStatus,
  Injectable,
} from '@nestjs/common';
import { AppErrorCode } from '../common/app-error-codes';
import { AppException } from '../common/app-exception';
import { PrismaService } from '../prisma/prisma.service';
import { AuthenticatedRequest } from '../auth/authenticated-request';

@Injectable()
export class SuperAdminGuard implements CanActivate {
  constructor(private readonly prisma: PrismaService) {}

  async canActivate(executionContext: ExecutionContext): Promise<boolean> {
    const request = executionContext
      .switchToHttp()
      .getRequest<AuthenticatedRequest>();
    const userId = request.authUserId;
    if (!userId) throw this.forbidden();
    const user = await this.prisma.user.findFirst({
      where: { id: userId, isActive: true, isSuperAdmin: true },
      select: { id: true },
    });
    if (!user) throw this.forbidden();
    return true;
  }

  private forbidden(): AppException {
    return new AppException(
      HttpStatus.FORBIDDEN,
      AppErrorCode.FORBIDDEN,
      'Super administrator access is required',
    );
  }
}
