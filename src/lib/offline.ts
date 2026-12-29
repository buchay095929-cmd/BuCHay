export interface QueuedSale {
  idempotencyKey: string;
  userId: string;
  storeId: string;
  saleType: "retail" | "wholesale";
  customerId: string | null;
  discountAmount: number;
  cashReceived: number;
  items: Array<{ product_id: string; quantity: number }>;
  payments: Array<{ method: string; amount: number }>;
  createdAt: string;
}

const DB_NAME = "buchay-msrc";
const DB_VERSION = 1;
const PRODUCT_STORE = "products";
const QUEUE_STORE = "queued-sales";
const META_STORE = "workspace";

export interface CachedWorkspace {
  profile: { id: string; store_id: string | null; role_id: string | null; full_name: string };
  storeName: string;
  permissions: string[];
  taxRate: number;
}

function openDb(): Promise<IDBDatabase> {
  return new Promise((resolve, reject) => {
    const request = indexedDB.open(DB_NAME, DB_VERSION);
    request.onupgradeneeded = () => {
      const db = request.result;
      if (!db.objectStoreNames.contains(PRODUCT_STORE)) db.createObjectStore(PRODUCT_STORE, { keyPath: "id" });
      if (!db.objectStoreNames.contains(QUEUE_STORE)) db.createObjectStore(QUEUE_STORE, { keyPath: "idempotencyKey" });
      if (!db.objectStoreNames.contains(META_STORE)) db.createObjectStore(META_STORE);
    };
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error ?? new Error("Unable to open offline storage"));
  });
}

export async function cacheWorkspace(workspace: CachedWorkspace): Promise<void> {
  const db = await openDb();
  await new Promise<void>((resolve, reject) => {
    const request = db.transaction(META_STORE, "readwrite").objectStore(META_STORE).put(workspace, "current");
    request.onsuccess = () => resolve();
    request.onerror = () => reject(request.error ?? new Error("Unable to cache workspace"));
  });
  db.close();
}

export async function readCachedWorkspace(): Promise<CachedWorkspace | undefined> {
  const db = await openDb();
  const workspace = await new Promise<CachedWorkspace | undefined>((resolve, reject) => {
    const request = db.transaction(META_STORE, "readonly").objectStore(META_STORE).get("current");
    request.onsuccess = () => resolve(request.result as CachedWorkspace | undefined);
    request.onerror = () => reject(request.error ?? new Error("Unable to read cached workspace"));
  });
  db.close();
  return workspace;
}

export async function cacheProducts<T extends { id: string }>(products: T[]): Promise<void> {
  const db = await openDb();
  await new Promise<void>((resolve, reject) => {
    const tx = db.transaction(PRODUCT_STORE, "readwrite");
    const store = tx.objectStore(PRODUCT_STORE);
    store.clear();
    products.forEach((product) => store.put(product));
    tx.oncomplete = () => resolve();
    tx.onerror = () => reject(tx.error ?? new Error("Unable to cache products"));
  });
  db.close();
}

export async function readCachedProducts<T>(): Promise<T[]> {
  const db = await openDb();
  const products = await new Promise<T[]>((resolve, reject) => {
    const request = db.transaction(PRODUCT_STORE, "readonly").objectStore(PRODUCT_STORE).getAll();
    request.onsuccess = () => resolve(request.result as T[]);
    request.onerror = () => reject(request.error ?? new Error("Unable to read cached products"));
  });
  db.close();
  return products;
}

export async function queueSale(sale: QueuedSale): Promise<void> {
  const db = await openDb();
  await new Promise<void>((resolve, reject) => {
    const request = db.transaction(QUEUE_STORE, "readwrite").objectStore(QUEUE_STORE).add(sale);
    request.onsuccess = () => resolve();
    request.onerror = () => reject(request.error ?? new Error("Unable to queue sale"));
  });
  db.close();
}

export async function queueSaleWithStockReservation<T extends { id: string; quantity: number }>(
  sale: QueuedSale,
  items: Array<{ product_id: string; quantity: number }>
): Promise<T[]> {
  const db = await openDb();
  const updatedProducts = await new Promise<T[]>((resolve, reject) => {
    const tx = db.transaction([QUEUE_STORE, PRODUCT_STORE], "readwrite");
    const productStore = tx.objectStore(PRODUCT_STORE);
    const updated = new Map<string, T>();
    tx.objectStore(QUEUE_STORE).add(sale);
    for (const item of items) {
      const request = productStore.get(item.product_id);
      request.onsuccess = () => {
        const product = request.result as T | undefined;
        if (!product || product.quantity < item.quantity) {
          tx.abort();
          return;
        }
        const reserved = { ...product, quantity: product.quantity - item.quantity };
        updated.set(product.id, reserved);
        productStore.put(reserved);
      };
    }
    tx.oncomplete = () => resolve([...updated.values()]);
    tx.onabort = () => reject(tx.error ?? new Error("Cached stock is insufficient for this offline sale"));
    tx.onerror = () => reject(tx.error ?? new Error("Unable to queue offline sale"));
  });
  db.close();
  return updatedProducts;
}

export async function readQueuedSales(): Promise<QueuedSale[]> {
  const db = await openDb();
  const sales = await new Promise<QueuedSale[]>((resolve, reject) => {
    const request = db.transaction(QUEUE_STORE, "readonly").objectStore(QUEUE_STORE).getAll();
    request.onsuccess = () => resolve(request.result as QueuedSale[]);
    request.onerror = () => reject(request.error ?? new Error("Unable to read queued sales"));
  });
  db.close();
  return sales.sort((a, b) => a.createdAt.localeCompare(b.createdAt));
}

export async function removeQueuedSale(idempotencyKey: string): Promise<void> {
  const db = await openDb();
  await new Promise<void>((resolve, reject) => {
    const request = db.transaction(QUEUE_STORE, "readwrite").objectStore(QUEUE_STORE).delete(idempotencyKey);
    request.onsuccess = () => resolve();
    request.onerror = () => reject(request.error ?? new Error("Unable to remove synced sale"));
  });
  db.close();
}
