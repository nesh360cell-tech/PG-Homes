import { HttpException, HttpStatus } from '@nestjs/common';
import { AppErrorCode } from './app-error-codes';

export class AppException extends HttpException {
  constructor(
    status: HttpStatus,
    code: AppErrorCode,
    message: string,
  ) {
    super({ code, message }, status);
  }
}
