import { z } from 'zod';
import { createApi } from '../../lib/http.js';
import { Catalog, Item, available, view } from '../catalog/catalog.js';

const api = createApi('Announcements', '/api/v1/announcements');
export default api;
api.route({ method: 'get', path: '/', summary: 'Announcements to show on the home screen', response: z.array(Item), handler: async () => (await Catalog.announcements.find(available()).sort({ order: 1, _id: -1 }).limit(10).lean()).map(view) });
