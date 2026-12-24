/**
 * Minimal Plex Media Server API client for collection tagging.
 * Plex ignores provider-supplied collections in TV libraries, so collections
 * are set on the items directly — the same API Plex Web and Kometa use.
 */

import axios, { AxiosInstance } from 'axios';

export interface PlexShow {
  ratingKey: string; // Plex's own item key
  guid: string; // provider guid, e.g. tv.plex.agents.custom.anime://show/anidb-show-15910
  title: string;
  collections: string[];
}

export interface PlexCollection {
  ratingKey: string;
  title: string;
  thumb?: string;
  summary?: string;
  /** undefined when Plex didn't report it — never treated as empty */
  childCount?: number;
}

export interface PlexMetadataProvider {
  id: string;
  identifier: string;
  title: string;
  uri: string;
}

export class PlexClient {
  private http: AxiosInstance;

  constructor(baseURL: string, token: string) {
    this.http = axios.create({
      baseURL: baseURL.replace(/\/$/, ''),
      timeout: 30000,
      headers: { Accept: 'application/json', 'X-Plex-Token': token },
    });
  }

  /** Library section key by title (case-insensitive) */
  async findSection(title: string): Promise<{ key: string; type: string } | null> {
    const res = await this.http.get('/library/sections');
    const dirs: any[] = res.data?.MediaContainer?.Directory || [];
    const d = dirs.find((x) => String(x.title).toLowerCase() === title.toLowerCase());
    return d ? { key: String(d.key), type: String(d.type) } : null;
  }

  async listSectionTitles(): Promise<string[]> {
    const res = await this.http.get('/library/sections');
    return (res.data?.MediaContainer?.Directory || []).map((x: any) => String(x.title));
  }

  /** All shows of a section with guid and (possibly truncated) collection tags */
  async listShows(sectionKey: string): Promise<PlexShow[]> {
    const res = await this.http.get(`/library/sections/${sectionKey}/all`, { params: { type: 2 } });
    const items: any[] = res.data?.MediaContainer?.Metadata || [];
    return items.map((m) => ({
      ratingKey: String(m.ratingKey),
      guid: String(m.guid || ''),
      title: String(m.title || ''),
      collections: (m.Collection || []).map((c: any) => String(c.tag)),
    }));
  }

  /** Full collection list of one item (the section listing may truncate tags) */
  async getItemCollections(ratingKey: string): Promise<string[]> {
    const res = await this.http.get(`/library/metadata/${ratingKey}`);
    const m = res.data?.MediaContainer?.Metadata?.[0];
    return (m?.Collection || []).map((c: any) => String(c.tag));
  }

  /**
   * Sets the item's collections and locks the field so agent refreshes keep it.
   * Plex only adds the collections it is sent, it doesn't drop the others, so
   * the ones in `remove` are taken off with collection[].tag.tag- afterwards.
   * Plex separates several names there with commas, so each is removed on its own.
   */
  async setItemCollections(sectionKey: string, ratingKey: string, collections: string[], remove: string[] = []): Promise<void> {
    const params: Record<string, string | number> = { type: 2, id: ratingKey, 'collection.locked': 1 };
    collections.forEach((c, i) => {
      params[`collection[${i}].tag.tag`] = c;
    });
    await this.http.put(`/library/sections/${sectionKey}/all`, null, { params });
    for (const c of remove) {
      await this.http.put(`/library/sections/${sectionKey}/all`, null, {
        params: { type: 2, id: ratingKey, 'collection[].tag.tag-': c, 'collection.locked': 1 },
      });
    }
  }

  async listCollections(sectionKey: string): Promise<PlexCollection[]> {
    const res = await this.http.get(`/library/sections/${sectionKey}/collections`);
    return (res.data?.MediaContainer?.Metadata || []).map((c: any) => ({
      ratingKey: String(c.ratingKey),
      title: String(c.title),
      thumb: c.thumb,
      summary: c.summary,
      childCount: c.childCount === undefined || c.childCount === null ? undefined : Number(c.childCount),
    }));
  }

  async deleteCollection(collectionKey: string): Promise<void> {
    await this.http.delete(`/library/collections/${collectionKey}`);
  }

  async setCollectionPoster(collectionKey: string, url: string): Promise<void> {
    await this.http.post(`/library/metadata/${collectionKey}/posters`, null, { params: { url } });
  }

  async setCollectionSummary(sectionKey: string, collectionKey: string, summary: string): Promise<void> {
    await this.http.put(`/library/sections/${sectionKey}/all`, null, {
      params: { type: 18, id: collectionKey, 'summary.value': summary, 'summary.locked': 1 },
    });
  }

  /** Metadata providers registered with this Plex Media Server */
  async listMetadataProviders(): Promise<PlexMetadataProvider[]> {
    const res = await this.http.get('/media/providers/metadata');
    return (res.data?.MediaContainer?.MetadataAgentProvider || []).map((p: any) => ({
      id: String(p.id),
      identifier: String(p.identifier || ''),
      title: String(p.title || ''),
      uri: String(p.uri || ''),
    }));
  }

  /** Registers a provider; Plex reads its definition from the URI */
  async addMetadataProvider(uri: string): Promise<void> {
    await this.http.post('/media/providers/metadata', null, { params: { uri } });
  }

  /** Makes Plex read the provider definition again (identifier, title, types) */
  async updateMetadataProvider(id: string, uri: string): Promise<void> {
    await this.http.put(`/media/providers/metadata/${id}`, null, { params: { uri } });
  }

  /** Re-matches an item to a provider guid (what "Fix Match" does) */
  async matchItem(ratingKey: string, guid: string, name: string): Promise<void> {
    await this.http.put(`/library/metadata/${ratingKey}/match`, null, { params: { guid, name } });
  }
}
