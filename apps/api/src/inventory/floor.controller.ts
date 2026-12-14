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
import {
  CreateFloorDto,
  FloorQueryDto,
} from './dto/floor.dto';

@Controller('properties/:propertyId/buildings/:buildingId/floors')
export class FloorController {
  @Post()
  @RequirePermission('inventory.manage', {
    propertyIdSource: 'params',
    propertyIdKey: 'propertyId',
  })
  create(
    @Param('propertyId') propertyId: string,
    @Param('buildingId') buildingId: string,
    @Body() input: CreateFloorDto,
  ) {
    return this.inventory.createFloor(propertyId, buildingId, input);
  }

  constructor(private readonly inventory: InventoryService) {}

  @Get()
  @RequirePermission('property.read', {
    propertyIdSource: 'params',
    propertyIdKey: 'propertyId',
  })
  list(
    @Param('propertyId') propertyId: string,
    @Param('buildingId') buildingId: string,
    @Query() query: FloorQueryDto,
  ) {
    return this.inventory.listFloors(propertyId, buildingId, query);
  }

  @Get(':floorId')
  @RequirePermission('property.read', {
    propertyIdSource: 'params',
    propertyIdKey: 'propertyId',
  })
  get(
    @Param('propertyId') propertyId: string,
    @Param('buildingId') buildingId: string,
    @Param('floorId') floorId: string,
  ) {
    return this.inventory.getFloor(propertyId, buildingId, floorId);
  }

}
