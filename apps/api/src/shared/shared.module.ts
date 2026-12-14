import { Global, Module } from '@nestjs/common';
import { PrismaService } from '../prisma/prisma.service';
import { RedisService } from '../redis/redis.service';
import { TenantContextService } from '../tenant/tenant-context.service';
import { TenantPrismaService } from '../tenant/tenant-prisma.service';

@Global()
@Module({
  providers: [
    PrismaService,
    RedisService,
    TenantContextService,
    TenantPrismaService,
  ],
  exports: [
    PrismaService,
    RedisService,
    TenantContextService,
    TenantPrismaService,
  ],
})
export class SharedModule {}
