import { Module } from '@nestjs/common';
import { AuthorizationModule } from '../authorization/authorization.module';
import {
  LinkCategoriesController,
  LinksController,
} from './links.controller';
import { LinksService } from './links.service';

@Module({
  imports: [AuthorizationModule],
  controllers: [LinksController, LinkCategoriesController],
  providers: [LinksService],
})
export class LinksModule {}
