import { randomUUID } from 'node:crypto';
import { Injectable, Logger, NestMiddleware } from '@nestjs/common';
import { NextFunction, Request, Response } from 'express';
import { runWithAuditRequestIp } from './audit-request-ip';

export interface CorrelatedRequest extends Request {
  correlationId: string;
}

@Injectable()
export class CorrelationIdMiddleware implements NestMiddleware {
  private readonly logger = new Logger(CorrelationIdMiddleware.name);
  private readonly validId = /^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$/;

  use(request: Request, response: Response, next: NextFunction): void {
    const suppliedId = request.get('x-correlation-id');
    const correlationId =
      suppliedId && this.validId.test(suppliedId) ? suppliedId : randomUUID();
    const correlatedRequest = request as CorrelatedRequest;
    correlatedRequest.correlationId = correlationId;
    response.locals.correlationId = correlationId;
    response.setHeader('X-Correlation-ID', correlationId);

    const startedAt = Date.now();
    response.once('finish', () => {
      this.logger.log(
        JSON.stringify({
          event: 'http_request',
          correlationId,
          method: request.method,
          path: request.path,
          statusCode: response.statusCode,
          durationMs: Date.now() - startedAt,
        }),
      );
    });

    runWithAuditRequestIp(request.ip, next);
  }
}
