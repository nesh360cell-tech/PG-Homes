import { AsyncLocalStorage } from 'node:async_hooks';

const requestIpStorage = new AsyncLocalStorage<string | undefined>();
const writeOperations = new Set([
  'create',
  'createMany',
  'createManyAndReturn',
  'upsert',
]);

export function runWithAuditRequestIp<T>(
  ip: string | undefined,
  callback: () => T,
): T {
  return requestIpStorage.run(ip, callback);
}

export function withAuditRequestIp<T extends object>(client: T): T {
  return new Proxy(client, {
    get(target, property) {
      if (property === 'auditEvent') {
        const delegate = Reflect.get(target, property, target);
        return new Proxy(delegate as object, {
          get(delegateTarget, operation) {
            const method = Reflect.get(delegateTarget, operation, delegateTarget);
            if (
              typeof operation === 'string' &&
              writeOperations.has(operation) &&
              typeof method === 'function'
            ) {
              return (args: unknown) =>
                Reflect.apply(method, delegateTarget, [
                  addRequestIpToAuditArgs(operation, args),
                ]);
            }
            return typeof method === 'function'
              ? method.bind(delegateTarget)
              : method;
          },
        });
      }

      const value = Reflect.get(target, property, target);
      if (property === '$transaction' && typeof value === 'function') {
        return (...args: unknown[]) => {
          const callback = args[0];
          if (typeof callback !== 'function') {
            return Reflect.apply(value, target, args);
          }
          const wrappedCallback = (transactionClient: object) =>
            Reflect.apply(callback, undefined, [
              withAuditRequestIp(transactionClient),
            ]);
          return Reflect.apply(value, target, [
            wrappedCallback,
            ...args.slice(1),
          ]);
        };
      }
      return typeof value === 'function' ? value.bind(target) : value;
    },
  });
}

function addRequestIpToAuditArgs(operation: string, value: unknown): unknown {
  const ip = requestIpStorage.getStore();
  if (!ip || !isRecord(value)) return value;

  if (operation === 'upsert') {
    return {
      ...value,
      create: withRequestIp(value.create, ip),
      update: withRequestIp(value.update, ip),
    };
  }
  return { ...value, data: withRequestIp(value.data, ip) };
}

function withRequestIp(value: unknown, ip: string): unknown {
  if (Array.isArray(value)) {
    return value.map((item) => withRequestIp(item, ip));
  }
  if (!isRecord(value)) return value;
  const metadata = value.metadata;
  return {
    ...value,
    metadata: {
      ...(isRecord(metadata) ? metadata : {}),
      ip,
    },
  };
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}
