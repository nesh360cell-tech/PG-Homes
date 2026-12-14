import { Injectable } from '@nestjs/common';
import { AsyncLocalStorage } from 'node:async_hooks';

export interface TenantContextValue {
  userId: string;
  membershipId: string;
  roleId: string;
  organizationId: string;
  roleKey: string;
  propertyIds: string[];
}

@Injectable()
export class TenantContextService {
  private readonly storage = new AsyncLocalStorage<TenantContextValue>();

  current(): TenantContextValue | undefined {
    return this.storage.getStore();
  }

  run<T>(context: TenantContextValue | undefined, callback: () => T): T {
    return context ? this.storage.run(context, callback) : callback();
  }
}
