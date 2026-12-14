import { EventEmitter } from 'node:events';
import { Logger } from '@nestjs/common';
import { Request, Response } from 'express';
import { CorrelationIdMiddleware } from './correlation-id.middleware';

function createRequest(correlationId?: string): Request {
  return Object.assign(new EventEmitter(), {
    method: 'GET',
    path: '/api/v1/health',
    get: jest.fn().mockReturnValue(correlationId),
  }) as unknown as Request;
}

function createResponse(): Response & EventEmitter {
  return Object.assign(new EventEmitter(), {
    locals: {},
    statusCode: 200,
    setHeader: jest.fn(),
  }) as unknown as Response & EventEmitter;
}

describe('CorrelationIdMiddleware', () => {
  afterEach(() => {
    jest.restoreAllMocks();
  });

  it('returns and logs a valid supplied correlation ID', () => {
    const middleware = new CorrelationIdMiddleware();
    const request = createRequest('client-request-42');
    const response = createResponse();
    const next = jest.fn();
    const log = jest
      .spyOn(Logger.prototype, 'log')
      .mockImplementation(() => undefined);

    middleware.use(request, response, next);
    response.emit('finish');

    expect(response.setHeader).toHaveBeenCalledWith(
      'X-Correlation-ID',
      'client-request-42',
    );
    expect(response.locals.correlationId).toBe('client-request-42');
    expect(next).toHaveBeenCalledTimes(1);
    expect(JSON.parse(log.mock.calls[0][0])).toMatchObject({
      event: 'http_request',
      correlationId: 'client-request-42',
      method: 'GET',
      path: '/api/v1/health',
      statusCode: 200,
    });
  });

  it('replaces an invalid supplied ID instead of echoing it', () => {
    const middleware = new CorrelationIdMiddleware();
    const request = createRequest('bad\r\nX-Injected: true');
    const response = createResponse();

    middleware.use(request, response, jest.fn());

    const correlationId = response.locals.correlationId as string;
    expect(correlationId).toMatch(
      /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i,
    );
    expect(response.setHeader).toHaveBeenCalledWith(
      'X-Correlation-ID',
      correlationId,
    );
  });
});
