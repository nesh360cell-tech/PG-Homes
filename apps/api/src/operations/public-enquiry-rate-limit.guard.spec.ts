import { ExecutionContext } from '@nestjs/common';
import { AppException } from '../common/app-exception';
import { PublicEnquiryRateLimitGuard } from './public-enquiry-rate-limit.guard';

describe('PublicEnquiryRateLimitGuard', () => {
  it('limits enquiry requests by client IP using Redis', async () => {
    const redis = {
      incrementWithExpiry: jest.fn().mockResolvedValue(11),
    };
    const guard = new PublicEnquiryRateLimitGuard(redis as never);
    const executionContext = {
      switchToHttp: () => ({
        getRequest: () => ({ ip: '192.0.2.10' }),
      }),
    } as ExecutionContext;

    let thrown: unknown;
    try {
      await guard.canActivate(executionContext);
    } catch (error) {
      thrown = error;
    }

    expect(thrown).toBeInstanceOf(AppException);
    expect((thrown as AppException).getStatus()).toBe(429);
    expect(redis.incrementWithExpiry).toHaveBeenCalledWith(
      'public:enquiry:192.0.2.10',
      60,
    );
  });
});
