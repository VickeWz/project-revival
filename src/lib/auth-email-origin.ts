/** Email links must open without a Lovable editor session or a native app scheme. */
export function authEmailOrigin(origin: string): string {
  const url = new URL(origin);
  if (!['http:', 'https:'].includes(url.protocol) || url.hostname.endsWith('.lovableproject.com')
    || /^(?:id-preview|project|preview).*\.lovable\.app$/.test(url.hostname)) {
    return 'https://second-life-project-archive.lovable.app';
  }
  return url.origin;
}