export interface HostedPrivacyLink {
  type?: number;
  url?: string;
}

const HTTP_URL: RegExp = /^https?:\/\/\S+$/i;

export function selectPrivacyStatementUrl(links: HostedPrivacyLink[], preferredType: number = 1): string | undefined {
  let fallback: string | undefined = undefined;
  for (let i = 0; i < links.length; i++) {
    const raw = links[i].url;
    const url = raw ? raw.trim() : '';
    if (!HTTP_URL.test(url)) continue;
    if (links[i].type === preferredType) return url;
    if (fallback === undefined) fallback = url;
  }
  return fallback;
}
