import { Module } from '@nestjs/common';
import { AuthorizationModule } from '../authorization/authorization.module';
import { OperationsController, PublicOperationsController } from './operations.controller';
import { OperationsService } from './operations.service';
import { PublicEnquiryRateLimitGuard } from './public-enquiry-rate-limit.guard';

@Module({
  imports: [AuthorizationModule],
  controllers: [OperationsController, PublicOperationsController],
  providers: [OperationsService, PublicEnquiryRateLimitGuard],
})
export class OperationsModule {}
