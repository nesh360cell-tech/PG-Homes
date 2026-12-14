import { Request } from 'express';
import type { PolicyRecordState } from '../authorization/policy.service';
import { TenantContextValue } from '../tenant/tenant-context.service';

export interface AuthenticatedRequest extends Request {
  tenantContext?: TenantContextValue;
  authUserId?: string;
  policyRecordState?: PolicyRecordState;
}
