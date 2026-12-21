import { getStore } from '@edgeone/pages-blob';
import { admin } from '../_usage/http.mjs';

export async function onRequest(context) {
  return admin(context, getStore);
}
