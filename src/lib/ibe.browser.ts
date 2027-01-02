import {
  MAX_IBE_DECOMPRESSED_BYTES,
  decodeOriginalIbeToJson,
  isOurFormat,
  OUR_KEY,
  xorBytes,
  extractScoreMeta,
} from './ibe.ts';
import { decodeMimiPayload, validateDecodedScore } from './ibe.payload.ts';
export { extractScoreMeta, MAX_IBE_DECOMPRESSED_BYTES };

/** 浏览器端受限 deflate 解压（流式读取 + 字节上限保护，防止解压炸弹） */
export async function inflateDeflate(
  bytes: Uint8Array,
  maxBytes = MAX_IBE_DECOMPRESSED_BYTES,
): Promise<Uint8Array> {
  const ds = new DecompressionStream('deflate');
  const source = new Uint8Array(bytes.byteLength);
  source.set(bytes);
  const stream = new Blob([source]).stream().pipeThrough(ds);
  const reader = stream.getReader();
  const chunks: Uint8Array[] = [];
  let totalBytes = 0;

  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      if (!value) continue;
      totalBytes += value.byteLength;
      if (totalBytes > maxBytes) {
        await reader.cancel().catch(() => {});
        throw new Error(`IBE 解压结果超过安全上限 (${maxBytes} 字节)`);
      }
      chunks.push(value);
    }
  } finally {
    reader.releaseLock();
  }

  const out = new Uint8Array(totalBytes);
  let offset = 0;
  for (const chunk of chunks) {
    out.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return out;
}

/** 浏览器端完整解码：原站 AR 格式 + 自有 MIMI 格式 */
export async function decodeIbeToJsonBrowser(
  ibe: Uint8Array,
  maxDecompressedBytes = MAX_IBE_DECOMPRESSED_BYTES,
): Promise<Record<string, unknown>> {
  if (isOurFormat(ibe)) {
    const body = xorBytes(ibe.subarray(4), OUR_KEY);
    const inflated = await inflateDeflate(
      new Uint8Array(body.buffer, body.byteOffset, body.length),
      maxDecompressedBytes,
    );
    const payload = JSON.parse(new TextDecoder().decode(inflated)) as Record<string, unknown>;
    return decodeMimiPayload(payload);
  }
  return validateDecodedScore(decodeOriginalIbeToJson(ibe, maxDecompressedBytes), '原站 IBE 乐谱');
}
