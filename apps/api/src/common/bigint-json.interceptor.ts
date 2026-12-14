import {
  CallHandler,
  ExecutionContext,
  Injectable,
  NestInterceptor,
} from '@nestjs/common';
import { map, Observable } from 'rxjs';

function toJsonSafe(value: unknown): unknown {
  if (typeof value === 'bigint') return value.toString();
  if (value instanceof Date || value === null || typeof value !== 'object') {
    return value;
  }
  if (Array.isArray(value)) return value.map(toJsonSafe);
  if ('toJSON' in value && typeof value.toJSON === 'function') {
    return toJsonSafe(value.toJSON());
  }
  return Object.fromEntries(
    Object.entries(value).map(([key, nested]) => [key, toJsonSafe(nested)]),
  );
}

@Injectable()
export class BigIntJsonInterceptor implements NestInterceptor {
  intercept(
    _executionContext: ExecutionContext,
    next: CallHandler,
  ): Observable<unknown> {
    return next.handle().pipe(map(toJsonSafe));
  }
}
