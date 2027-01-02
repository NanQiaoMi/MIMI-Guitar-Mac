import type { APIRoute } from 'astro';
import { db } from '../../lib/db.ts';
import {
  json,
  readJsonOrResponse,
  currentUser,
  MAX_ARTICLE_TITLE_LENGTH,
  MAX_ARTICLE_CATEGORY_LENGTH,
  MAX_ARTICLE_CONTENT_LENGTH,
} from '../../lib/api.ts';

/** 发布文章（登录态）：title/category/content */
export const POST: APIRoute = async ({ request, cookies }) => {
  const user = await currentUser(cookies);
  if (!user) return json({ error: '请先登录' }, 401);
  const parsed = await readJsonOrResponse(request);
  if (!parsed.ok) return parsed.response;
  const body = parsed.data;
  const title = String(body.title ?? '').trim();
  const content = String(body.content ?? '').trim();
  const category = String(body.category ?? '').trim() || null;
  if (!title || title.length > MAX_ARTICLE_TITLE_LENGTH) {
    return json({ error: `标题不能为空且不超过 ${MAX_ARTICLE_TITLE_LENGTH} 字` }, 400);
  }
  if (category && category.length > MAX_ARTICLE_CATEGORY_LENGTH) {
    return json({ error: `分类不能超过 ${MAX_ARTICLE_CATEGORY_LENGTH} 字` }, 400);
  }
  if (!content || content.length < 10) {
    return json({ error: '内容不能为空且不少于 10 字' }, 400);
  }
  if (content.length > MAX_ARTICLE_CONTENT_LENGTH) {
    return json({ error: `内容不能超过 ${MAX_ARTICLE_CONTENT_LENGTH} 字` }, 400);
  }
  const article = await db.article.create({ data: { title, content, category } });
  return json({ ok: true, id: article.id });
};
