// Safari only plays a video it can ask for in pieces, and Cloudflare's file hosting always sends the whole file.
// This answers those requests. _routes.json sends it the film and nothing else.
export default {
  async fetch(request, env) {
    const range = /^bytes=(\d*)-(\d*)$/.exec(request.headers.get('Range') ?? '');
    const headers = new Headers(request.headers);
    headers.delete('Range');
    if (range) for (const name of ['If-None-Match', 'If-Modified-Since']) headers.delete(name);
    const whole = await env.ASSETS.fetch(new Request(request.url, { method: request.method, headers }));
    const reply = new Headers(whole.headers);
    reply.set('Accept-Ranges', 'bytes');
    const wanted = request.headers.get('If-Range');
    if (!range || request.method !== 'GET' || whole.status !== 200 || !(range[1] || range[2]) || (wanted && wanted !== whole.headers.get('ETag'))) {
      return new Response(whole.body, { status: whole.status, headers: reply });
    }
    const film = await whole.arrayBuffer(), size = film.byteLength;
    const from = range[1] ? Number(range[1]) : Math.max(0, size - Number(range[2]));
    const to = range[1] && range[2] ? Math.min(Number(range[2]), size - 1) : size - 1;
    if (from > to) {
      reply.set('Content-Range', `bytes */${size}`);
      reply.delete('Content-Length');
      return new Response(null, { status: 416, headers: reply });
    }
    reply.set('Content-Range', `bytes ${from}-${to}/${size}`);
    reply.set('Content-Length', String(to - from + 1));
    return new Response(film.slice(from, to + 1), { status: 206, headers: reply });
  },
};
