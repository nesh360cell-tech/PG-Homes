import {
  CanActivate,
  ExecutionContext,
  HttpStatus,
  Injectable,
} from '@nestjs/common';
import { AppErrorCode } from '../common/app-error-codes';
import { AppException } from '../common/app-exception';
import { RedisService } from '../redis/redis.service';

@Injectable()
export class AuthRateLimitGuard implements CanActivate {
  constructor(private readonly redis: RedisService) {}

  async canActivate(context: ExecutionContext): Promise<boolean> {
    const request = context.switchToHttp().getRequest<{
      ip?: string;
      route?: { path?: string };
      method?: string;
      baseUrl?: string;
    }>();
    const route = `${request.method ?? 'UNKNOWN'}:${request.baseUrl ?? ''}${request.route?.path ?? ''}`;
    const key = `auth:rate:${route}:${request.ip ?? 'unknown'}`;
    const limit = route.includes('login') || route.includes('verify-email') ? 5 : 10;

    let attempts: number;
    try {
      attempts = await this.redis.incrementWithExpiry(key, 60);
    } catch (error) {
      throw new AppException(
        HttpStatus.SERVICE_UNAVAILABLE,
        AppErrorCode.INTERNAL_ERROR,
        'Authentication is temporarily unavailable',
      );
    }

    if (attempts > limit) {
      throw new AppException(
        HttpStatus.TOO_MANY_REQUESTS,
        AppErrorCode.TOO_MANY_REQUESTS,
        'Too many authentication attempts; try again later',
      );
    }
    return true;
  }
}
