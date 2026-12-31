/**
 * Lightweight IndexedDB wrapper for persisting user-imported/generated MIDI songs
 * across browser sessions.
 */
const DB_NAME = 'piano-web-store';
const DB_VERSION = 1;
const SONGS_STORE = 'songs';

export interface StoredSong {
  readonly id: string;
  readonly file: string;
  readonly title: string;
  readonly detail: string;
  readonly data: ArrayBuffer;
}

function openDb(): Promise<IDBDatabase> {
  return new Promise((resolve, reject) => {
    const req = indexedDB.open(DB_NAME, DB_VERSION);
    req.onupgradeneeded = () => {
      const db = req.result;
      if (!db.objectStoreNames.contains(SONGS_STORE)) {
        db.createObjectStore(SONGS_STORE, { keyPath: 'id' });
      }
    };
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(req.error);
  });
}

export async function loadStoredSongs(): Promise<StoredSong[]> {
  try {
    const db = await openDb();
    return await new Promise((resolve, reject) => {
      const tx = db.transaction(SONGS_STORE, 'readonly');
      const req = tx.objectStore(SONGS_STORE).getAll();
      req.onsuccess = () => resolve((req.result as StoredSong[]) ?? []);
      req.onerror = () => reject(req.error);
    });
  } catch {
    return [];
  }
}

export async function saveStoredSong(song: StoredSong): Promise<void> {
  const db = await openDb();
  await new Promise<void>((resolve, reject) => {
    const tx = db.transaction(SONGS_STORE, 'readwrite');
    tx.objectStore(SONGS_STORE).put(song);
    tx.oncomplete = () => resolve();
    tx.onerror = () => reject(tx.error);
  });
}

export async function deleteStoredSong(id: string): Promise<void> {
  const db = await openDb();
  await new Promise<void>((resolve, reject) => {
    const tx = db.transaction(SONGS_STORE, 'readwrite');
    tx.objectStore(SONGS_STORE).delete(id);
    tx.oncomplete = () => resolve();
    tx.onerror = () => reject(tx.error);
  });
}
