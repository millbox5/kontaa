import Link from "next/link";

import { Empty, Notice, PageHeader, Panel, Pill, StatCard } from "@/components/ui";
import { currentAdmin } from "@/lib/current-admin";
import { licenceServerConfigured } from "@/lib/env";
import { buildOffice, type OfficeComputer, type OfficePerson } from "@/lib/office";
import { type UnknownRecord } from "@/lib/pocketbase";
import { formatMoment } from "@/lib/records";
import { surveys, type Survey } from "@/lib/content/server";
import { OfficeLiveRefresh } from "./office-live-refresh";

export const metadata = { title: "Virtual office" };

function PersonCard({ person }: { person: OfficePerson }) {
  const accountTone = person.enabled ? "active" : "revoked";
  return (
    <article className="rounded-[14px] bg-surface p-4 shadow-card ring-1 ring-card-bd">
      <div className="flex items-start gap-3">
        <span className="grid size-10 shrink-0 place-items-center rounded-[12px] bg-primary/10 font-display text-[16px] font-bold text-primary">
          {person.name.slice(0, 1).toUpperCase()}
        </span>
        <div className="min-w-0 flex-1">
          <div className="flex flex-wrap items-center gap-2">
            <h3 className="truncate text-[14px] font-semibold text-ink">{person.name}</h3>
            <Pill tone={person.online ? "active" : "neutral"}>
              {person.online ? "online" : "away"}
            </Pill>
          </div>
          <p className="truncate text-[12px] text-ink-faint">{person.email || person.role || "Kontaa user"}</p>
        </div>
        <Pill tone={accountTone}>{person.accountStatus}</Pill>
      </div>

      <div className="mt-4 space-y-2 border-t border-divider pt-3">
        {person.computers.length ? (
          person.computers.map((computer) => <ComputerRow key={computer.id} computer={computer} />)
        ) : (
          <p className="text-[12px] text-ink-faint">No computer connected yet</p>
        )}
      </div>
    </article>
  );
}

function ComputerRow({ computer }: { computer: OfficeComputer }) {
  return (
    <div className="flex items-center gap-2 rounded-[10px] bg-surface-alt px-3 py-2">
      <span className={`size-2 shrink-0 rounded-full ${computer.online ? "bg-success" : "bg-ink-faint/40"}`} />
      <span className="min-w-0 flex-1 truncate text-[12px] font-medium text-ink">
        {computer.label}
      </span>
      <span className="shrink-0 text-[11px] text-ink-faint">
        {computer.appVersion ? `v${computer.appVersion} · ` : ""}
        {computer.lastSeenAt ? formatMoment(computer.lastSeenAt) : "not seen"}
      </span>
    </div>
  );
}

function FeedbackCard({ survey }: { survey: Survey }) {
  const title =
    Object.values(survey.translations).find((translation) => translation.title)?.title ??
    "Feedback question";
  return (
    <div className="flex items-center gap-3 rounded-[10px] bg-surface-alt px-3 py-2.5">
      <span className="size-2 shrink-0 rounded-full bg-primary" />
      <span className="min-w-0 flex-1 truncate text-[13px] text-ink">{title}</span>
      <Pill tone="active">{survey.answers} answers</Pill>
    </div>
  );
}

export default async function OfficePage() {
  const { pb } = await currentAdmin();
  const [schools, users, sessions, devices] = await Promise.all([
    pb.collection("schools").getFullList<UnknownRecord>({ sort: "name" }),
    pb.collection("users").getFullList<UnknownRecord>(),
    pb.collection("user_sessions").getFullList<UnknownRecord>({ sort: "-last_seen_at" }),
    pb.collection("sync_devices").getFullList<UnknownRecord>({ sort: "-last_seen_at" }),
  ]);
  const offices = buildOffice(schools, users, sessions, devices);
  const people = offices.flatMap((school) => school.people);
  const computers = [
    ...offices.flatMap((school) => school.people.flatMap((person) => person.computers)),
    ...offices.flatMap((school) => school.unassignedComputers),
  ];
  const onlinePeople = people.filter((person) => person.online).length;
  const onlineComputers = computers.filter((computer) => computer.online).length;

  let liveSurveys: Survey[] = [];
  let feedbackError = "";
  if (licenceServerConfigured()) {
    try {
      liveSurveys = (await surveys()).filter((survey) => survey.state === "live");
    } catch (cause) {
      feedbackError =
        cause instanceof Error ? cause.message : "Feedback status could not be loaded.";
    }
  }

  return (
    <div className="space-y-6">
      <PageHeader
        eyebrow="Schools"
        title="Virtual office"
        description="A live view of Kontaa people and the computers they use. Online means the app synced or checked in during the last 30 minutes."
        actions={<OfficeLiveRefresh />}
      />

      <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-4">
        <StatCard label="People" value={people.length} note={`${people.filter((person) => person.enabled).length} accounts enabled`} />
        <StatCard label="Online now" value={onlinePeople} note="Signed-in sessions active in the last 30 minutes" tone={onlinePeople ? "success" : "info"} />
        <StatCard label="Computers" value={computers.length} note={`${onlineComputers} synced in the last 30 minutes`} tone={onlineComputers ? "success" : "info"} />
        <StatCard label="Live feedback" value={liveSurveys.length} note={licenceServerConfigured() ? "Questions currently pushed to the app" : "Licensing server not configured"} tone="primary" />
      </div>

      <Panel
        title="Feedback being asked"
        description="Live questions are already pushed to the app. Review answers or send another question from Feedback."
        actions={
          <Link href="/feedback" className="text-[13px] font-semibold text-primary hover:underline">
            Push feedback
          </Link>
        }
      >
        {feedbackError ? (
          <Notice tone="error">{feedbackError}</Notice>
        ) : liveSurveys.length ? (
          <div className="space-y-2">
            {liveSurveys.map((survey) => <FeedbackCard key={survey.id} survey={survey} />)}
          </div>
        ) : (
          <Empty>
            {licenceServerConfigured()
              ? "No feedback questions are live. Push one to the app from Feedback."
              : "Configure the licensing server to see feedback questions."}
          </Empty>
        )}
      </Panel>

      {offices.length === 0 ? (
        <Panel title="School offices">
          <Empty>No schools, users or computers have registered yet.</Empty>
        </Panel>
      ) : (
        offices.map((school) => (
          <Panel
            key={school.id}
            title={school.name}
            description={[
              school.code,
              `${school.people.length} ${school.people.length === 1 ? "person" : "people"}`,
              `${school.people.reduce((sum, person) => sum + person.computers.length, 0) + school.unassignedComputers.length} computers`,
            ].filter(Boolean).join(" · ")}
          >
            {school.people.length || school.unassignedComputers.length ? (
              <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-3">
                {school.people.map((person) => <PersonCard key={person.id} person={person} />)}
                {school.unassignedComputers.map((computer) => (
                  <article key={computer.id} className="rounded-[14px] bg-surface p-4 shadow-card ring-1 ring-card-bd">
                    <div className="flex items-center gap-2">
                      <span className={`size-2 rounded-full ${computer.online ? "bg-success" : "bg-ink-faint/40"}`} />
                      <span className="text-[13px] font-semibold text-ink">Computer · no active user linked</span>
                    </div>
                    <div className="mt-3"><ComputerRow computer={computer} /></div>
                  </article>
                ))}
              </div>
            ) : (
              <Empty>No users or computers registered in this school.</Empty>
            )}
          </Panel>
        ))
      )}
    </div>
  );
}
