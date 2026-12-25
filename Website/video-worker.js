// Workers Static Assets returns the full file even when a video player requests a byte range.
export default {
  async fetch(request, env) {
    const asset = await env.ASSETS.fetch(request);
    if (asset.status !== 200 || asset.headers.get("Content-Type")?.split(";")[0] !== "video/mp4") {
      return asset;
    }

    const headers = new Headers(asset.headers);
    headers.set("Accept-Ranges", "bytes");
    const range = /^bytes=(\d*)-(\d*)$/i.exec(request.headers.get("Range"));
    const validator = request.headers.get("If-Range");
    if (request.method !== "GET" || !range || (!range[1] && !range[2]) ||
        (validator && validator !== headers.get("ETag") && validator !== headers.get("Last-Modified"))) {
      return new Response(asset.body, { headers });
    }

    const video = await asset.blob();
    const size = video.size;
    const start = range[1] ? Number(range[1]) : Math.max(0, size - Number(range[2]));
    const end = range[1] && range[2] ? Math.min(size - 1, Number(range[2])) : size - 1;
    if (start > end) {
      return new Response(null, { status: 416, headers: { "Content-Range": `bytes */${size}` } });
    }

    headers.set("Content-Range", `bytes ${start}-${end}/${size}`);
    headers.set("Content-Length", String(end - start + 1));
    const body = video.slice(start, end + 1);
    return new Response(body, { status: 206, headers });
  },
};
