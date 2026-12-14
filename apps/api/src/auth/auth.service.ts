import {
  HttpStatus,
  Injectable,
  Logger,
  UnauthorizedException,
} from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import { Prisma, UserMembership } from "../prisma/generated-prisma";
import * as argon2 from 'argon2';
import {
  createHmac,
  randomInt,
  randomUUID,
  timingSafeEqual,
} from 'node:crypto';
import { AppErrorCode } from '../common/app-error-codes';
import { AppException } from '../common/app-exception';
import { PrismaService } from '../prisma/prisma.service';
import { RedisService } from '../redis/redis.service';
import { TenantContextValue } from '../tenant/tenant-context.service';
import { PLATFORM_PERMISSION_SET } from '../authorization/permission-catalog';
import { LoginDto } from './dto/login.dto';
import { OwnerSignupDto } from './dto/owner-signup.dto';
import { EmailVerificationService } from './email-verification.service';

interface TokenPayload {
  sub: string;
  membershipId: string | null;
  typ: 'access' | 'refresh';
  jti?: string;
}

interface RefreshSession {
  userId: string;
  membershipId: string | null;
}

interface MembershipWithContext extends UserMembership {
  organization: { id: string; isActive: boolean };
  role: { key: string };
  assignments: Array<{ propertyId: string }>;
}

@Injectable()
export class AuthService {
  private readonly logger = new Logger(AuthService.name);
  private readonly verificationTtlSeconds = 600;
  private readonly refreshTtlSeconds = 7 * 24 * 60 * 60;

  constructor(
    private readonly prisma: PrismaService,
    private readonly redis: RedisService,
    private readonly jwt: JwtService,
    private readonly verificationEmail: EmailVerificationService,
  ) {}

  async ownerSignup(input: OwnerSignupDto): Promise<{ message: string }> {
    const email = input.email.trim().toLowerCase();
    const passwordHash = await argon2.hash(input.password, {
      type: argon2.argon2id,
    });
    const slugBase =
      input.organizationName
        .normalize('NFKD')
        .toLowerCase()
        .replace(/[\u0300-\u036f]/g, '')
        .replace(/[^a-z0-9]+/g, '-')
        .replace(/^-|-$/g, '')
        .slice(0, 48) || 'organization';
    const slug = `${slugBase}-${randomUUID().slice(0, 8)}`;

    try {
      await this.prisma.$transaction(async (transaction) => {
        const ownerRole = await transaction.role.findFirst({
          where: { organizationId: null, key: 'owner_admin', isSystem: true },
          select: { id: true },
        });
        if (!ownerRole) {
          throw new AppException(
            HttpStatus.SERVICE_UNAVAILABLE,
            AppErrorCode.INTERNAL_ERROR,
            'Default roles have not been seeded',
          );
        }

        const organization = await transaction.organization.create({
          data: { name: input.organizationName.trim(), slug },
          select: { id: true },
        });
        const user = await transaction.user.create({
          data: {
            email,
            phone: input.phone?.trim() || null,
            name: input.name.trim(),
            passwordHash,
          },
          select: { id: true },
        });
        await transaction.userMembership.create({
          data: {
            organizationId: organization.id,
            userId: user.id,
            roleId: ownerRole.id,
          },
        });
      });
    } catch (error) {
      if (
        error instanceof Prisma.PrismaClientKnownRequestError &&
        error.code === 'P2002'
      ) {
        throw new AppException(
          HttpStatus.CONFLICT,
          AppErrorCode.EMAIL_ALREADY_REGISTERED,
          'Email or phone is already registered',
        );
      }
      throw error;
    }

    await this.sendVerification(email);
    return { message: 'Check your email for a verification code' };
  }

  async verifyEmail(emailInput: string, code: string): Promise<{ message: string }> {
    const email = emailInput.trim().toLowerCase();
    const attempts = await this.redis.incrementWithExpiry(
      `auth:verification:attempt:${this.hashKey(email)}`,
      this.verificationTtlSeconds,
    );
    if (attempts > 5) {
      throw new AppException(
        HttpStatus.TOO_MANY_REQUESTS,
        AppErrorCode.TOO_MANY_REQUESTS,
        'Too many verification attempts; request a new code later',
      );
    }
    const key = this.verificationKey(email);
    const stored = await this.redis.get(key);
    if (!stored) {
      throw this.invalidVerificationCode();
    }

    let challenge: { userId: string; codeHash: string };
    try {
      challenge = JSON.parse(stored) as { userId: string; codeHash: string };
    } catch {
      await this.redis.delete(key);
      throw this.invalidVerificationCode();
    }

    const expected = Buffer.from(challenge.codeHash, 'hex');
    const actual = Buffer.from(this.hashVerificationCode(email, code), 'hex');
    if (
      expected.length !== actual.length ||
      !timingSafeEqual(expected, actual)
    ) {
      throw this.invalidVerificationCode();
    }

    const updated = await this.prisma.user.updateMany({
      where: { id: challenge.userId, email, emailVerifiedAt: null },
      data: { emailVerifiedAt: new Date() },
    });
    if (updated.count !== 1) {
      await this.redis.delete(key);
      throw this.invalidVerificationCode();
    }
    await this.redis.delete(key);
    await this.redis.delete(`auth:verification:attempt:${this.hashKey(email)}`);
    return { message: 'Email verified' };
  }

  async resendVerification(emailInput: string): Promise<{ message: string }> {
    const email = emailInput.trim().toLowerCase();
    const user = await this.prisma.user.findUnique({
      where: { email },
      select: { id: true, emailVerifiedAt: true },
    });
    if (user && !user.emailVerifiedAt) {
      await this.sendVerification(email, user.id);
    }
    return { message: 'If the account needs verification, a code will be sent' };
  }

  async login(input: LoginDto): Promise<Record<string, unknown>> {
    const email = input.email.trim().toLowerCase();
    const user = await this.prisma.user.findUnique({
      where: { email },
    });
    if (!user || !(await argon2.verify(user.passwordHash, input.password))) {
      throw new AppException(
        HttpStatus.UNAUTHORIZED,
        AppErrorCode.INVALID_CREDENTIALS,
        'Email or password is incorrect',
      );
    }
    if (!user.isActive) {
      throw new AppException(
        HttpStatus.FORBIDDEN,
        AppErrorCode.ACCOUNT_DISABLED,
        'Account is disabled',
      );
    }
    if (!user.emailVerifiedAt) {
      throw new AppException(
        HttpStatus.FORBIDDEN,
        AppErrorCode.EMAIL_NOT_VERIFIED,
        'Verify your email before signing in',
      );
    }

    const memberships = (await this.prisma.userMembership.findMany({
      where: {
        userId: user.id,
        isActive: true,
        organization: { isActive: true },
        ...(input.membershipId ? { id: input.membershipId } : {}),
      },
      include: {
        organization: { select: { id: true, isActive: true } },
        role: { select: { key: true } },
        assignments: { select: { propertyId: true } },
      },
    })) as MembershipWithContext[];

    if (memberships.length > 1 && !input.membershipId) {
      throw new AppException(
        HttpStatus.CONFLICT,
        AppErrorCode.MEMBERSHIP_SELECTION_REQUIRED,
        'Choose one of your memberships to sign in',
      );
    }

    const membership = memberships[0];
    if (!membership && !user.isSuperAdmin) {
      throw new AppException(
        HttpStatus.UNAUTHORIZED,
        AppErrorCode.INVALID_CREDENTIALS,
        'Email or password is incorrect',
      );
    }

    const tokenPair = await this.issueTokens(
      user.id,
      membership?.id ?? null,
    );
    return {
      ...tokenPair,
      organizationId: membership?.organizationId ?? null,
      propertyIds: membership?.assignments.map(({ propertyId }) => propertyId) ?? [],
    };
  }

  async refresh(refreshToken: string): Promise<Record<string, unknown>> {
    const payload = await this.verifyToken(refreshToken, 'refresh');
    if (!payload.jti) {
      throw this.invalidRefreshToken();
    }

    const stored = await this.redis.consume(this.refreshKey(payload.jti));
    if (!stored) {
      throw this.invalidRefreshToken();
    }
    let session: RefreshSession;
    try {
      session = JSON.parse(stored) as RefreshSession;
    } catch {
      throw this.invalidRefreshToken();
    }
    if (
      session.userId !== payload.sub ||
      session.membershipId !== payload.membershipId
    ) {
      throw this.invalidRefreshToken();
    }

    const user = await this.prisma.user.findFirst({
      where: { id: session.userId, isActive: true, emailVerifiedAt: { not: null } },
      select: { id: true, isSuperAdmin: true },
    });
    if (!user) {
      throw this.invalidRefreshToken();
    }
    if (session.membershipId) {
      const membership = await this.prisma.userMembership.findFirst({
        where: {
          id: session.membershipId,
          userId: user.id,
          isActive: true,
          organization: { isActive: true },
        },
        select: { id: true },
      });
      if (!membership) throw this.invalidRefreshToken();
    } else if (!user.isSuperAdmin) {
      throw this.invalidRefreshToken();
    }

    return this.issueTokens(session.userId, session.membershipId);
  }

  async logout(refreshToken: string): Promise<{ message: string }> {
    const payload = await this.verifyToken(refreshToken, 'refresh');
    if (!payload.jti) throw this.invalidRefreshToken();
    await this.redis.delete(this.refreshKey(payload.jti));
    return { message: 'Signed out' };
  }

  async me(
    userId: string,
    tenantContext?: TenantContextValue,
  ): Promise<{
    user: { id: string; email: string; name: string };
    role: { id?: string; key: string; name: string };
    permissions: string[];
    organizationId: string | null;
    membershipId: string | null;
    propertyIds: string[];
  }> {
    const user = await this.prisma.user.findFirst({
      where: { id: userId, isActive: true },
      select: { id: true, email: true, name: true, isSuperAdmin: true },
    });
    if (!user) throw this.invalidSession();

    if (user.isSuperAdmin) {
      return {
        user: { id: user.id, email: user.email, name: user.name },
        role: { key: 'super_admin', name: 'Super Admin' },
        permissions: [...PLATFORM_PERMISSION_SET].sort(),
        organizationId: null,
        membershipId: null,
        propertyIds: [],
      };
    }
    if (!tenantContext || tenantContext.userId !== user.id) {
      throw new AppException(
        HttpStatus.UNAUTHORIZED,
        AppErrorCode.AUTHENTICATION_REQUIRED,
        'A valid organization session is required',
      );
    }

    const membership = await this.prisma.userMembership.findFirst({
      where: {
        id: tenantContext.membershipId,
        userId: user.id,
        organizationId: tenantContext.organizationId,
        isActive: true,
        organization: { isActive: true },
      },
      include: {
        role: { select: { id: true, key: true, name: true } },
        assignments: { select: { propertyId: true } },
      },
    });
    if (!membership) throw this.invalidSession();

    const grants = await this.prisma.rolePermission.findMany({
      where: {
        roleId: membership.roleId,
        OR: [
          { organizationId: null },
          { organizationId: tenantContext.organizationId },
        ],
      },
      select: { permission: { select: { key: true } } },
    });

    return {
      user: { id: user.id, email: user.email, name: user.name },
      role: membership.role,
      permissions: [...new Set(grants.map(({ permission }) => permission.key))].sort(),
      organizationId: tenantContext.organizationId,
      membershipId: membership.id,
      propertyIds: membership.assignments.map(({ propertyId }) => propertyId).sort(),
    };
  }

  private async sendVerification(email: string, userId?: string): Promise<void> {
    const sends = await this.redis.incrementWithExpiry(
      `auth:verification:send:${this.hashKey(email)}`,
      15 * 60,
    );
    if (sends > 3) {
      throw new AppException(
        HttpStatus.TOO_MANY_REQUESTS,
        AppErrorCode.TOO_MANY_REQUESTS,
        'Too many verification emails; try again later',
      );
    }
    const existing = userId
      ? { id: userId }
      : await this.prisma.user.findUnique({
          where: { email },
          select: { id: true },
        });
    if (!existing) return;

    const code = randomInt(100000, 1000000).toString();
    const key = this.verificationKey(email);
    await this.redis.set(
      key,
      JSON.stringify({
        userId: existing.id,
        codeHash: this.hashVerificationCode(email, code),
      }),
      this.verificationTtlSeconds,
    );
    try {
      await this.verificationEmail.sendCode(email, code);
    } catch (error) {
      await this.redis.delete(key);
      throw error;
    }
  }

  private async issueTokens(
    userId: string,
    membershipId: string | null,
  ): Promise<{
    accessToken: string;
    refreshToken: string;
    tokenType: 'Bearer';
    expiresIn: number;
  }> {
    const accessSecret = this.secret('JWT_ACCESS_SECRET');
    const refreshSecret = this.secret('JWT_REFRESH_SECRET');
    const jti = randomUUID();
    const common = { sub: userId, membershipId };
    const [accessToken, refreshToken] = await Promise.all([
      this.jwt.signAsync(
        { ...common, typ: 'access' },
        {
          secret: accessSecret,
          expiresIn: '15m',
          issuer: 'pg-hostel-api',
          audience: 'pg-hostel-client',
          algorithm: 'HS256',
        },
      ),
      this.jwt.signAsync(
        { ...common, typ: 'refresh', jti },
        {
          secret: refreshSecret,
          expiresIn: this.refreshTtlSeconds,
          issuer: 'pg-hostel-api',
          audience: 'pg-hostel-client',
          algorithm: 'HS256',
        },
      ),
    ]);

    await this.redis.set(
      this.refreshKey(jti),
      JSON.stringify({ userId, membershipId }),
      this.refreshTtlSeconds,
    );
    return {
      accessToken,
      refreshToken,
      tokenType: 'Bearer',
      expiresIn: 15 * 60,
    };
  }

  private async verifyToken(
    token: string,
    type: TokenPayload['typ'],
  ): Promise<TokenPayload> {
    const secret = this.secret(
      type === 'access' ? 'JWT_ACCESS_SECRET' : 'JWT_REFRESH_SECRET',
    );
    try {
      const payload = await this.jwt.verifyAsync<TokenPayload>(token, {
        secret,
        issuer: 'pg-hostel-api',
        audience: 'pg-hostel-client',
        algorithms: ['HS256'],
      });
      if (
        payload.typ !== type ||
        typeof payload.sub !== 'string' ||
        !(payload.membershipId === null || typeof payload.membershipId === 'string')
      ) {
        throw new Error('Invalid token claims');
      }
      return payload;
    } catch {
      throw type === 'refresh'
        ? this.invalidRefreshToken()
        : new UnauthorizedException('Invalid access token');
    }
  }

  private verificationKey(email: string): string {
    return `auth:verification:${this.hashKey(email)}`;
  }

  private refreshKey(jti: string): string {
    return `auth:refresh:${jti}`;
  }

  private hashKey(value: string): string {
    return createHmac('sha256', this.secret('VERIFICATION_TOKEN_SECRET'))
      .update(value)
      .digest('hex');
  }

  private hashVerificationCode(email: string, code: string): string {
    return createHmac('sha256', this.secret('VERIFICATION_TOKEN_SECRET'))
      .update(`${email}:${code}`)
      .digest('hex');
  }

  private secret(name: string): string {
    const secret = process.env[name];
    if (!secret || secret.length < 32) {
      this.logger.error(`${name} must be configured with at least 32 characters`);
      throw new AppException(
        HttpStatus.INTERNAL_SERVER_ERROR,
        AppErrorCode.INTERNAL_ERROR,
        'Authentication is not configured',
      );
    }
    return secret;
  }

  private invalidVerificationCode(): AppException {
    return new AppException(
      HttpStatus.BAD_REQUEST,
      AppErrorCode.INVALID_VERIFICATION_CODE,
      'Verification code is invalid or expired',
    );
  }

  private invalidRefreshToken(): AppException {
    return new AppException(
      HttpStatus.UNAUTHORIZED,
      AppErrorCode.REFRESH_TOKEN_INVALID,
      'Refresh token is invalid or expired',
    );
  }

  private invalidSession(): AppException {
    return new AppException(
      HttpStatus.UNAUTHORIZED,
      AppErrorCode.AUTHENTICATION_REQUIRED,
      'A valid session is required',
    );
  }
}
