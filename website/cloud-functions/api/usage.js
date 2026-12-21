import { getStore } from '@edgeone/pages-blob';
import { report } from '../_usage/http.mjs';

export async function onRequest(context) {
  return report(context, getStore);
}
