import {
  CanActivate,
  ExecutionContext,
  HttpStatus,
  Injectable,
} from "@nestjs/common";
import { AppErrorCode } from "../../common/app-error-codes";
import { AppException } from "../../common/app-exception";
import { RedisService } from "../../redis/redis.service";

@Injectable()
export class WhatsAppWebhookRateLimitGuard implements CanActivate {
  constructor(private readonly redis: RedisService) {}

  async canActivate(context: ExecutionContext): Promise<boolean> {
    const request = context.switchToHttp().getRequest<{ ip?: string }>();
    let attempts: number;
    try {
      attempts = await this.redis.incrementWithExpiry(
        `public:webhook:whatsapp:${request.ip ?? "unknown"}`,
        60,
      );
    } catch {
      throw new AppException(
        HttpStatus.SERVICE_UNAVAILABLE,
        AppErrorCode.INTEGRATION_UNAVAILABLE,
        "WhatsApp webhook is temporarily unavailable",
      );
    }
    if (attempts > 60) {
      throw new AppException(
        HttpStatus.TOO_MANY_REQUESTS,
        AppErrorCode.TOO_MANY_REQUESTS,
        "Too many webhook requests",
      );
    }
    return true;
  }
}
