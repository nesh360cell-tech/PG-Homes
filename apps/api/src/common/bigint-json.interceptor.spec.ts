import { CallHandler, ExecutionContext } from '@nestjs/common';
import { lastValueFrom, of } from 'rxjs';
import { BigIntJsonInterceptor } from './bigint-json.interceptor';

describe('BigIntJsonInterceptor', () => {
  it('serializes paise BigInts without changing date serialization', async () => {
    const createdAt = new Date('2025-01-01T00:00:00.000Z');
    const handler = {
      handle: () => of({ amountPaise: 12345n, createdAt }),
    } as CallHandler;

    const result = await lastValueFrom(
      new BigIntJsonInterceptor().intercept(
        {} as ExecutionContext,
        handler,
      ),
    );

    expect(result).toEqual({ amountPaise: '12345', createdAt });
  });
});
