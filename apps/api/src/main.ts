import { resolve } from 'node:path';
import { config } from 'dotenv';
import 'reflect-metadata';
import { ValidationPipe } from '@nestjs/common';
import { NestFactory } from '@nestjs/core';
import { AppModule } from './app.module';
import { CorrelationIdMiddleware } from './common/correlation-id.middleware';
import { StableExceptionFilter } from './common/stable-exception.filter';

config({ path: resolve(process.cwd(), '../../.env') });
config();

function trustProxySetting(value: string | undefined): boolean | number | string {
  const setting = value?.trim();
  if (!setting || setting === 'false') return false;
  if (setting === 'true') return true;
  const hops = Number(setting);
  return Number.isInteger(hops) && hops >= 0 ? hops : setting;
}

async function bootstrap(): Promise<void> {
  const app = await NestFactory.create(AppModule, { rawBody: true });
  app.getHttpAdapter().getInstance().set(
    'trust proxy',
    trustProxySetting(process.env.TRUST_PROXY),
  );
  const correlationIdMiddleware = new CorrelationIdMiddleware();
  app.use(correlationIdMiddleware.use.bind(correlationIdMiddleware));
  app.setGlobalPrefix('api/v1');
  app.useGlobalPipes(
    new ValidationPipe({
      whitelist: true,
      forbidNonWhitelisted: true,
      transform: true,
    }),
  );
  app.useGlobalFilters(new StableExceptionFilter());

  await app.listen(Number(process.env.API_PORT ?? 3000));
}

bootstrap();
