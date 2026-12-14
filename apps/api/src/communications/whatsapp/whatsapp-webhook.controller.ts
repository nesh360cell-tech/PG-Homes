import {
  Controller,
  Get,
  HttpStatus,
  Post,
  Query,
  RawBodyRequest,
  Req,
  Res,
  UseGuards,
} from "@nestjs/common";
import type { Request, Response } from "express";
import { AppErrorCode } from "../../common/app-error-codes";
import { AppException } from "../../common/app-exception";
import { WhatsAppWebhookRateLimitGuard } from "./whatsapp-webhook-rate-limit.guard";
import { WhatsAppWebhookService } from "./whatsapp-webhook.service";

@Controller("webhooks/whatsapp")
@UseGuards(WhatsAppWebhookRateLimitGuard)
export class WhatsAppWebhookController {
  constructor(private readonly webhook: WhatsAppWebhookService) {}

  @Get()
  verify(
    @Query() query: Record<string, string | undefined>,
    @Res() response: Response,
  ) {
    const challenge = query["hub.challenge"];
    if (
      !challenge ||
      !this.webhook.verifyHandshake(
        query["hub.mode"],
        query["hub.verify_token"],
      )
    ) {
      throw new AppException(
        HttpStatus.FORBIDDEN,
        AppErrorCode.AUTHENTICATION_REQUIRED,
        "WhatsApp webhook verification failed",
      );
    }
    return response.status(HttpStatus.OK).type("text/plain").send(challenge);
  }

  @Post()
  async receive(
    @Req() request: RawBodyRequest<Request>,
    @Res() response: Response,
  ) {
    const signature = request.headers["x-hub-signature-256"];
    const value = Array.isArray(signature) ? signature[0] : signature;
    if (!this.webhook.verifySignature(request.rawBody, value)) {
      throw new AppException(
        HttpStatus.UNAUTHORIZED,
        AppErrorCode.AUTHENTICATION_REQUIRED,
        "Invalid WhatsApp webhook signature",
      );
    }
    if (!request.rawBody) {
      return response.status(HttpStatus.OK).json({ received: true });
    }
    let payload: unknown;
    try {
      payload = JSON.parse(request.rawBody.toString("utf8"));
    } catch {
      return response.status(HttpStatus.OK).json({ received: true });
    }
    if (typeof payload === "object" && payload !== null) {
      await this.webhook.enqueueVerifiedPayload(payload as { entry?: unknown });
    }
    return response.status(HttpStatus.OK).json({ received: true });
  }
}
