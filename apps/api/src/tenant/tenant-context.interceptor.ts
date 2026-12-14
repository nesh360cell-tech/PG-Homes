import {
  CallHandler,
  ExecutionContext,
  Injectable,
  NestInterceptor,
} from '@nestjs/common';
import { Observable } from 'rxjs';
import { TenantContextValue } from './tenant-context.service';
import { AuthenticatedRequest } from '../auth/authenticated-request';
import { TenantContextService } from './tenant-context.service';

@Injectable()
export class TenantContextInterceptor implements NestInterceptor {
  constructor(private readonly tenantContext: TenantContextService) {}

  intercept(
    executionContext: ExecutionContext,
    next: CallHandler,
  ): Observable<unknown> {
    const request = executionContext
      .switchToHttp()
      .getRequest<AuthenticatedRequest>();
    const context = request.tenantContext as TenantContextValue | undefined;

    return new Observable((subscriber) =>
      this.tenantContext.run(context, () =>
        next.handle().subscribe(subscriber),
      ),
    );
  }
}
