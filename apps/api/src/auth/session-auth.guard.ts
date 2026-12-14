import {
  CanActivate,
  ExecutionContext,
  HttpStatus,
  Injectable,
} from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import { PrismaService } from '../prisma/prisma.service';
import { TenantContextValue } from '../tenant/tenant-context.service';
import { AuthenticatedRequest } from './authenticated-request';
import { AppErrorCode } from '../common/app-error-codes';
import { AppException } from '../common/app-exception';

interface AccessPayload {
  sub: string;
  membershipId: string | null;
  typ: 'access';
}

@Injectable()
export class SessionAuthGuard implements CanActivate {
  constructor(
    private readonly jwt: JwtService,
    private readonly prisma: PrismaService,
  ) {}

  async canActivate(context: ExecutionContext): Promise<boolean> {
    const request = context.switchToHttp().getRequest<AuthenticatedRequest>();
    const authorization = request.headers.authorization;
    const token = authorization?.startsWith('Bearer ')
      ? authorization.slice('Bearer '.length)
      : undefined;
    if (!token) throw this.unauthorized();

    const secret = this.accessSecret();
    let payload: AccessPayload;
    try {
      payload = await this.jwt.verifyAsync<AccessPayload>(token, {
        secret,
        issuer: 'pg-hostel-api',
        audience: 'pg-hostel-client',
        algorithms: ['HS256'],
      });
    } catch {
      throw this.unauthorized();
    }
    if (
      payload.typ !== 'access' ||
      typeof payload.sub !== 'string' ||
      !(payload.membershipId === null || typeof payload.membershipId === 'string')
    ) {
      throw this.unauthorized();
    }
    request.authUserId = payload.sub;

    if (payload.membershipId) {
      const membership = await this.prisma.userMembership.findFirst({
        where: {
          id: payload.membershipId,
          userId: payload.sub,
          isActive: true,
          user: { isActive: true },
          organization: { isActive: true },
        },
        include: {
          organization: { select: { id: true } },
          role: { select: { key: true } },
          assignments: { select: { propertyId: true } },
        },
      });
      if (!membership) throw this.unauthorized();
      const tenantContext: TenantContextValue = {
        userId: payload.sub,
        membershipId: membership.id,
        roleId: membership.roleId,
        organizationId: membership.organization.id,
        roleKey: membership.role.key,
        propertyIds: membership.assignments.map(({ propertyId }) => propertyId),
      };
      request.tenantContext = tenantContext;
      return true;
    }

    const superAdmin = await this.prisma.user.findFirst({
      where: { id: payload.sub, isActive: true, isSuperAdmin: true },
      select: { id: true },
    });
    if (!superAdmin) throw this.unauthorized();
    return true;
  }

  private accessSecret(): string {
    const secret = process.env.JWT_ACCESS_SECRET;
    if (!secret || secret.length < 32) {
      throw new AppException(
        HttpStatus.INTERNAL_SERVER_ERROR,
        AppErrorCode.INTERNAL_ERROR,
        'Authentication is not configured',
      );
    }
    return secret;
  }

  private unauthorized(): AppException {
    return new AppException(
      HttpStatus.UNAUTHORIZED,
      AppErrorCode.AUTHENTICATION_REQUIRED,
      'A valid session is required',
    );
  }
}
