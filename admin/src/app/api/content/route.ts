import { Forbidden, json, jsonError, requireAdmin } from "@/lib/auth";
import {
  contentOverview,
  createAnnouncement,
  deleteAnnouncement,
  deleteIllustration,
  patchIllustration,
  updateAnnouncement,
  type AnnouncementInput,
} from "@/lib/content/server";
import { licenceServerConfigured } from "@/lib/env";

const ID = /^[a-f0-9]{8,32}$/;

/** The illustration and every announcement, for the App content page. */
export async function GET(request: Request) {
  try {
    if (!licenceServerConfigured()) {
      throw new Forbidden(400, "The licensing server is not configured on this panel.");
    }
    requireAdmin(request);
    return json(await contentOverview());
  } catch (error) {
    return jsonError(error);
  }
}

/** Announcements and the illustration's settings (the image itself: ./illustration). */
export async function POST(request: Request) {
  try {
    if (!licenceServerConfigured()) {
      throw new Forbidden(400, "The licensing server is not configured on this panel.");
    }
    const { email } = requireAdmin(request, true);
    const body = (await request.json().catch(() => ({}))) as Record<string, unknown>;
    const id = String(body.id ?? "");

    switch (body.action) {
      case "create":
        return json(await createAnnouncement(body.announcement as AnnouncementInput, email));
      case "update":
        if (!ID.test(id)) throw new Forbidden(400, "The announcement was not named.");
        return json(
          await updateAnnouncement(id, body.announcement as Partial<AnnouncementInput>, email),
        );
      case "delete":
        if (!ID.test(id)) throw new Forbidden(400, "The announcement was not named.");
        return json(await deleteAnnouncement(id, email));
      case "illustration":
        return json(
          await patchIllustration(
            {
              alt: typeof body.alt === "string" ? body.alt : undefined,
              enabled: typeof body.enabled === "boolean" ? body.enabled : undefined,
            },
            email,
          ),
        );
      case "remove-illustration":
        return json(await deleteIllustration(email));
      default:
        throw new Forbidden(400, "Unknown action.");
    }
  } catch (error) {
    return jsonError(error);
  }
}
