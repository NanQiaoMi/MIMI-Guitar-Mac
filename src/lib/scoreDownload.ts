import { open, type FileHandle } from 'node:fs/promises';

export const MAX_DOWNLOAD_SCORE_BYTES = 16 * 1024 * 1024; // 16 MiB
const READ_CHUNK_BYTES = 64 * 1024;

export type ReadBoundedScoreResult =
  | { ok: true; data: Uint8Array }
  | { ok: false; status: 404 | 413 | 422; message: string };

/**
 * 单次 open + fstat + 受限分块读取本地曲谱文件：
 * 避免 existsSync/statSync/readFileSync 之间的竞态，并在读取前/中强制大小上限。
 */
export async function readBoundedScoreFile(
  filePath: string,
  maxBytes = MAX_DOWNLOAD_SCORE_BYTES,
): Promise<ReadBoundedScoreResult> {
  let handle: FileHandle;
  try {
    handle = await open(filePath, 'r');
  } catch (error) {
    const code = (error as NodeJS.ErrnoException | null)?.code;
    if (code === 'ENOENT' || code === 'ENOTDIR') {
      return { ok: false, status: 404, message: 'file missing' };
    }
    return { ok: false, status: 422, message: 'score file is not readable' };
  }

  try {
    const stats = await handle.stat();
    if (!stats.isFile()) {
      return { ok: false, status: 422, message: 'score file is not a regular file' };
    }
    if (stats.size === 0) {
      return { ok: false, status: 422, message: 'score file is empty' };
    }
    if (stats.size > maxBytes) {
      return { ok: false, status: 413, message: `score file exceeds size limit (${maxBytes} bytes)` };
    }

    const chunks: Uint8Array[] = [];
    let totalBytes = 0;
    const scratch = Buffer.allocUnsafe(Math.min(READ_CHUNK_BYTES, Math.max(1, maxBytes)));

    while (true) {
      const { bytesRead } = await handle.read(scratch, 0, scratch.length, null);
      if (bytesRead === 0) break;
      totalBytes += bytesRead;
      if (totalBytes > maxBytes) {
        return { ok: false, status: 413, message: `score file exceeds size limit (${maxBytes} bytes)` };
      }
      chunks.push(new Uint8Array(scratch.subarray(0, bytesRead)));
    }

    if (totalBytes === 0) {
      return { ok: false, status: 422, message: 'score file is empty' };
    }

    const out = new Uint8Array(totalBytes);
    let offset = 0;
    for (const chunk of chunks) {
      out.set(chunk, offset);
      offset += chunk.byteLength;
    }
    return { ok: true, data: out };
  } catch {
    return { ok: false, status: 422, message: 'score file is not readable' };
  } finally {
    await handle.close().catch(() => {});
  }
}
