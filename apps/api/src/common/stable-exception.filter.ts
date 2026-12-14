import {
  ArgumentsHost,
  Catch,
  ExceptionFilter,
  HttpException,
  HttpStatus,
  Logger,
} from '@nestjs/common';
import { Response } from 'express';
import { AppErrorCode } from './app-error-codes';
import { CorrelatedRequest } from './correlation-id.middleware';

@Catch()
export class StableExceptionFilter implements ExceptionFilter {
  private readonly logger = new Logger(StableExceptionFilter.name);

  catch(exception: unknown, host: ArgumentsHost): void {
    const http = host.switchToHttp();
    const request = http.getRequest<CorrelatedRequest>();
    if (!(exception instanceof HttpException)) {
      this.logger.error(
        JSON.stringify({
          event: 'unhandled_exception',
          correlationId: request.correlationId,
          method: request.method,
          path: request.path,
          error:
            exception instanceof Error ? exception.stack : String(exception),
        }),
      );
    }

    const response = http.getResponse<Response>();
    const status =
      exception instanceof HttpException
        ? exception.getStatus()
        : HttpStatus.INTERNAL_SERVER_ERROR;
    const code = this.getCode(status);
    const message =
      exception instanceof HttpException
        ? exception.getResponse()
        : 'Unexpected server error';
    const responseBody =
      typeof message === 'object' && message !== null
        ? (message as { code?: string; message?: string | string[] })
        : undefined;

    response.status(status).json({
      code: responseBody?.code ?? code,
      message:
        typeof message === 'string'
          ? message
          : responseBody?.message ?? 'Request failed',
    });
  }

  private getCode(status: number): AppErrorCode {
    switch (status) {
      case HttpStatus.BAD_REQUEST:
      case HttpStatus.UNPROCESSABLE_ENTITY:
        return AppErrorCode.VALIDATION_FAILED;
      case HttpStatus.UNAUTHORIZED:
        return AppErrorCode.UNAUTHORIZED;
      case HttpStatus.FORBIDDEN:
        return AppErrorCode.FORBIDDEN;
      case HttpStatus.NOT_FOUND:
        return AppErrorCode.NOT_FOUND;
      case HttpStatus.TOO_MANY_REQUESTS:
        return AppErrorCode.TOO_MANY_REQUESTS;
      default:
        return AppErrorCode.INTERNAL_ERROR;
    }
  }
}
