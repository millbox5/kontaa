/**
 * What the panel pushes into the app: the dashboard illustration and the
 * announcement banner. Stored on the licensing server, read by every installed
 * app every few minutes.
 */

import { licenceAdminToken, licenceServerUrl, PanelConfigError } from "@/lib/env";
import { call } from "@/lib/licence/server";

export type AnnouncementKind = "info" | "update" | "warning" | "success";

export interface AnnouncementText {
  title: string;
  body: string;
}

export interface Announcement {
  id: string;
  kind: AnnouncementKind;
  /** Language code (en, rw, fr, sw, …) to text. */
  translations: Record<string, AnnouncementText>;
  defaultLanguage: string;
  /** Empty: every school. */
  schoolCode: string;
  linkUrl: string;
  linkLabel: string;
  dismissible: boolean;
  active: boolean;
  startsAt: string | null;
  endsAt: string | null;
  createdAt: string;
  updatedAt: string;
  createdBy: string;
  state: "live" | "scheduled" | "ended" | "paused";
}

export type AnnouncementInput = Pick<
  Announcement,
  | "kind"
  | "translations"
  | "defaultLanguage"
  | "schoolCode"
  | "linkUrl"
  | "linkLabel"
  | "dismissible"
  | "active"
  | "startsAt"
  | "endsAt"
>;

export interface Illustration {
  version: string;
  format: string;
  size: number;
  alt: string;
  enabled: boolean;
  updatedAt: string;
  updatedBy: string;
  /** Relative to the licensing server. */
  path: string;
}

export interface AppContentOverview {
  illustration: Illustration | null;
  announcements: Announcement[];
  /** Absent on a server that predates feedback requests. */
  surveys?: Survey[];
  /** Direct messages sent from the app's Support page. */
  feedbackMessages?: DirectFeedbackMessage[];
  maxImageBytes: number;
  kinds: AnnouncementKind[];
}

export async function contentOverview(): Promise<AppContentOverview> {
  return call<AppContentOverview>("/api/v1/admin/content");
}

export async function createAnnouncement(body: AnnouncementInput, actor: string): Promise<Announcement> {
  return call<Announcement>("/api/v1/admin/content/announcements", { body, actor });
}

export async function updateAnnouncement(
  id: string,
  body: Partial<AnnouncementInput>,
  actor: string,
): Promise<Announcement> {
  return call<Announcement>(`/api/v1/admin/content/announcements/${encodeURIComponent(id)}`, {
    method: "PUT",
    body,
    actor,
  });
}

export async function deleteAnnouncement(id: string, actor: string): Promise<unknown> {
  return call(`/api/v1/admin/content/announcements/${encodeURIComponent(id)}`, {
    method: "DELETE",
    actor,
  });
}

export async function patchIllustration(
  body: { alt?: string; enabled?: boolean },
  actor: string,
): Promise<Illustration> {
  return call<Illustration>("/api/v1/admin/content/illustration", { method: "PATCH", body, actor });
}

export async function deleteIllustration(actor: string): Promise<unknown> {
  return call("/api/v1/admin/content/illustration", { method: "DELETE", actor });
}

/** Where an illustration upload goes, with the admin token attached. */
export function illustrationUploadTarget(alt: string): { url: string; token: string } {
  const base = licenceServerUrl();
  if (!base) {
    throw new PanelConfigError("LICENCE_SERVER_URL is not set; app content is unavailable.");
  }
  const query = alt ? `?alt=${encodeURIComponent(alt)}` : "";
  return { url: `${base}/api/v1/admin/content/illustration${query}`, token: licenceAdminToken() };
}

// --------------------------------------------------------------------------- //
// Feedback requests: a popup in the app asking one question.
// --------------------------------------------------------------------------- //

export type SurveyKind = "rating" | "choice" | "yesno" | "text";

export interface SurveyText {
  title: string;
  body: string;
  /** Choice questions only; the same order in every language. */
  options?: string[];
}

export interface Survey {
  id: string;
  kind: SurveyKind;
  translations: Record<string, SurveyText>;
  defaultLanguage: string;
  schoolCode: string;
  targetUserId: string;
  allowComment: boolean;
  active: boolean;
  /** Bumped by "Ask again": each round pops up once per person. */
  round: number;
  startsAt: string | null;
  endsAt: string | null;
  createdAt: string;
  updatedAt: string;
  createdBy: string;
  state: "live" | "scheduled" | "ended" | "paused";
  /** Answers in the current round. */
  answers: number;
}

export type SurveyInput = Pick<
  Survey,
  | "kind"
  | "translations"
  | "defaultLanguage"
  | "schoolCode"
  | "targetUserId"
  | "allowComment"
  | "active"
  | "startsAt"
  | "endsAt"
>;

export interface FeedbackRecipient {
  id: string;
  name: string;
  email: string;
  active: boolean;
}

export interface DirectFeedbackMessage {
  id: string;
  schoolCode: string;
  userName: string;
  userEmail: string;
  appVersion: string;
  message: string;
  createdAt: string;
}

export interface SurveyAnswer {
  id: string;
  schoolCode: string;
  userName: string;
  userEmail: string;
  language: string;
  appVersion: string;
  value: number | null;
  comment: string;
  createdAt: string;
}

export interface SurveyResults {
  survey: Survey;
  round: number;
  rounds: number[];
  summary: { total: number; average?: number | null; counts?: number[] };
  answers: SurveyAnswer[];
}

export async function surveys(): Promise<Survey[]> {
  return (await contentOverview()).surveys ?? [];
}

export async function feedbackRecipients(school: string): Promise<FeedbackRecipient[]> {
  const query = `?school=${encodeURIComponent(school)}`;
  const result = await call<{ recipients: FeedbackRecipient[] }>(
    `/api/v1/admin/content/feedback-recipients${query}`,
  );
  return result.recipients;
}

export async function createSurvey(body: SurveyInput, actor: string): Promise<Survey> {
  return call<Survey>("/api/v1/admin/content/surveys", { body, actor });
}

export async function updateSurvey(id: string, body: Partial<SurveyInput>, actor: string): Promise<Survey> {
  return call<Survey>(`/api/v1/admin/content/surveys/${encodeURIComponent(id)}`, { method: "PUT", body, actor });
}

export async function askSurveyAgain(id: string, actor: string): Promise<Survey> {
  return call<Survey>(`/api/v1/admin/content/surveys/${encodeURIComponent(id)}/ask-again`, {
    method: "POST",
    actor,
  });
}

export async function deleteSurvey(id: string, actor: string): Promise<unknown> {
  return call(`/api/v1/admin/content/surveys/${encodeURIComponent(id)}`, { method: "DELETE", actor });
}

export async function surveyResults(id: string, round?: number): Promise<SurveyResults> {
  const query = round ? `?round=${round}` : "";
  return call<SurveyResults>(`/api/v1/admin/content/surveys/${encodeURIComponent(id)}/results${query}`);
}
