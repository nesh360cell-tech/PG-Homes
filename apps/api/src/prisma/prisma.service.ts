import { Injectable, OnModuleDestroy } from '@nestjs/common';
import { PrismaClient } from "./generated-prisma";
import { withAuditRequestIp } from '../common/audit-request-ip';
import { createPrismaAdapter } from './create-prisma-adapter';

@Injectable()
export class PrismaService extends PrismaClient implements OnModuleDestroy {
  constructor() {
    super({ adapter: createPrismaAdapter() });
    return withAuditRequestIp(this);
  }

  async onModuleDestroy(): Promise<void> {
    await this.$disconnect();
  }
}
