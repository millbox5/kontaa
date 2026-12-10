import { NextResponse } from "next/server";

import {
  buildAndroidRolloutBashScript,
  buildAndroidRolloutScript,
  rolloutApiOrigin,
} from "@/lib/android-rollout";
import { licenceServerUrl } from "@/lib/env";

export const dynamic = "force-dynamic";

export async function GET(
  _request: Request,
  { params }: { params: Promise<{ token: string; platform: string }> },
) {
  const { token, platform } = await params;
  if (!/^[A-Za-z0-9_-]{32,64}$/.test(token)) {
    return new Response("Not found", { status: 404 });
  }
  if (platform !== "linux" && platform !== "windows") {
    return new Response("Not found", { status: 404 });
  }

  const apiUrl = licenceServerUrl();
  if (!apiUrl) return new Response("Not found", { status: 404 });

  const apiOrigin = rolloutApiOrigin(apiUrl);
  const authorization = await fetch(
    `${apiOrigin}/api/v1/app/android-rollout/${encodeURIComponent(token)}`,
    { cache: "no-store" },
  );
  if (authorization.status === 404) {
    return new Response("Not found", { status: 404 });
  }
  if (!authorization.ok) {
    throw new Error(`The rollout service replied ${authorization.status}.`);
  }

  const script =
    platform === "linux"
      ? buildAndroidRolloutBashScript(apiOrigin)
      : buildAndroidRolloutScript(apiOrigin);
  return new NextResponse(script, {
    headers: {
      "Cache-Control": "no-store",
      "Content-Type": "text/plain; charset=utf-8",
      "X-Content-Type-Options": "nosniff",
    },
  });
}
