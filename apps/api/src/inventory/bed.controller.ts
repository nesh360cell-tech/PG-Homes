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
  AvailableBedsQueryDto,
  BedQueryDto,
  CreateBedDto,
} from './dto/bed.dto';

@Controller(
  'properties/:propertyId/buildings/:buildingId/floors/:floorId/rooms/:roomId/beds',
)
export class BedController {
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
    @Param('roomId') roomId: string,
    @Body() input: CreateBedDto,
  ) {
    return this.inventory.createBed(
      propertyId,
      buildingId,
      floorId,
      roomId,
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
    @Param('roomId') roomId: string,
    @Query() query: BedQueryDto,
  ) {
    return this.inventory.listBeds(
      propertyId,
      buildingId,
      floorId,
      roomId,
      query,
    );
  }

  @Get(':bedId')
  @RequirePermission('property.read', {
    propertyIdSource: 'params',
    propertyIdKey: 'propertyId',
  })
  get(
    @Param('propertyId') propertyId: string,
    @Param('buildingId') buildingId: string,
    @Param('floorId') floorId: string,
    @Param('roomId') roomId: string,
    @Param('bedId') bedId: string,
  ) {
    return this.inventory.getBed(
      propertyId,
      buildingId,
      floorId,
      roomId,
      bedId,
    );
  }

}

@Controller('beds')
export class AvailableBedsController {
  constructor(private readonly inventory: InventoryService) {}

  @Get('available')
  @RequirePermission('allocation.read', {
    propertyIdSource: 'query',
    propertyIdKey: 'propertyId',
  })
  available(@Query() query: AvailableBedsQueryDto) {
    return this.inventory.listAvailableBeds(query);
  }
}
