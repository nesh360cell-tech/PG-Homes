import {
  Body,
  Controller,
  Get,
  Param,
  Post,
  Query,
} from '@nestjs/common';
import { RequirePermission } from '../authorization/require-permission.decorator';
import { InventoryService } from './inventory.service';
import { CreateRoomDto, RoomQueryDto } from './dto/room.dto';

@Controller(
  'properties/:propertyId/buildings/:buildingId/floors/:floorId/rooms',
)
export class RoomController {
  constructor(private readonly inventory: InventoryService) {}

  @Post()
  @RequirePermission('inventory.manage', {
    propertyIdSource: 'params',
    propertyIdKey: 'propertyId',
  })
  create(
    @Param('propertyId') propertyId: string,
    @Param('buildingId') buildingId: string,
    @Param('floorId') floorId: string,
    @Body() input: CreateRoomDto,
  ) {
    return this.inventory.createRoom(
      propertyId,
      buildingId,
      floorId,
      input,
    );
  }

  @Get()
  @RequirePermission('property.read', {
    propertyIdSource: 'params',
    propertyIdKey: 'propertyId',
  })
  list(
    @Param('propertyId') propertyId: string,
    @Param('buildingId') buildingId: string,
    @Param('floorId') floorId: string,
    @Query() query: RoomQueryDto,
  ) {
    return this.inventory.listRooms(
      propertyId,
      buildingId,
      floorId,
      query,
    );
  }

  @Get(':roomId')
  @RequirePermission('property.read', {
    propertyIdSource: 'params',
    propertyIdKey: 'propertyId',
  })
  get(
    @Param('propertyId') propertyId: string,
    @Param('buildingId') buildingId: string,
    @Param('floorId') floorId: string,
    @Param('roomId') roomId: string,
  ) {
    return this.inventory.getRoom(propertyId, buildingId, floorId, roomId);
  }

}
