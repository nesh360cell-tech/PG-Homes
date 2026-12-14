import { Module } from '@nestjs/common';
import { AuthorizationModule } from '../authorization/authorization.module';
import { BedController, AvailableBedsController } from './bed.controller';
import { BuildingController } from './building.controller';
import { FloorController } from './floor.controller';
import { InventoryService } from './inventory.service';
import { PropertyController } from './property.controller';
import { PropertyLinksService } from './property-links.service';
import { RoomController } from './room.controller';
import { ChangeRequestController } from './change-request.controller';
import { ChangeRequestService } from './change-request.service';

@Module({
  imports: [AuthorizationModule],
  controllers: [
    PropertyController,
    BuildingController,
    FloorController,
    RoomController,
    BedController,
    AvailableBedsController,
    ChangeRequestController,
  ],
  providers: [InventoryService, PropertyLinksService, ChangeRequestService],
})
export class InventoryModule {}
