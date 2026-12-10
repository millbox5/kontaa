import { Forbidden, json, jsonError, requireAdminIdentity } from "@/lib/auth";
import {
  askSurveyAgain,
  contentOverview,
  createAnnouncement,
  createSurvey,
  feedbackRecipients,
  deleteSurvey,
  surveyResults,
  updateSurvey,
  type SurveyInput,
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
    requireAdminIdentity(request);
    const url = new URL(request.url);
    const recipientsSchool = url.searchParams.get("recipients");
    if (recipientsSchool) {
      return json({ recipients: await feedbackRecipients(recipientsSchool) });
    }
    const results = url.searchParams.get("results");
    if (results) {
      if (!ID.test(results)) throw new Forbidden(400, "That feedback request id is not valid.");
      const round = Number(url.searchParams.get("round") ?? "") || undefined;
      return json(await surveyResults(results, round));
    }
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
    const { email } = requireAdminIdentity(request, true);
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
      case "survey-create":
        return json(await createSurvey(body.survey as SurveyInput, email));
      case "survey-update":
        if (!ID.test(id)) throw new Forbidden(400, "The feedback request was not named.");
        return json(await updateSurvey(id, body.survey as Partial<SurveyInput>, email));
      case "survey-ask-again":
        if (!ID.test(id)) throw new Forbidden(400, "The feedback request was not named.");
        return json(await askSurveyAgain(id, email));
      case "survey-delete":
        if (!ID.test(id)) throw new Forbidden(400, "The feedback request was not named.");
        return json(await deleteSurvey(id, email));
      case "remove-illustration":
        return json(await deleteIllustration(email));
      default:
        throw new Forbidden(400, "Unknown action.");
    }
  } catch (error) {
    return jsonError(error);
  }
}
