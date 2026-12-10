import Link from "next/link";

import { Empty, Notice, PageHeader, Panel, Pill, Row, StatCard, Table, Cell } from "@/components/ui";
import { licenceServerConfigured } from "@/lib/env";
import { officeSnapshot } from "@/lib/office-server";
import { surveys, type Survey } from "@/lib/content/server";
import { formatMoment } from "@/lib/records";
import { buildOfficeSnapshot } from "@/lib/office";
import { OfficeScene } from "@/components/office-scene";
import { OfficeLiveRefresh } from "./office-live-refresh";

export const metadata = { title: "Virtual office" };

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
  const { sessions, devices, generatedAt } = await officeSnapshot();
  const schools = buildOfficeSnapshot({ sessions, devices, generatedAt });
  const now = Date.parse(generatedAt);
  const onlineSessions = sessions.filter((session) => session.active);
  const people = new Set(sessions.map((session) => session.email || session.userName).filter(Boolean));
  const onlinePeople = new Set(
    onlineSessions.map((session) => session.email || session.userName).filter(Boolean),
  );
  const onlineDevices = devices.filter((device) => {
    const seen = Date.parse(device.lastSeenAt);
    return Number.isFinite(seen) && now - seen < 30 * 60 * 1000;
  }).length;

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
        description="A live view of Kontaa people and their sessions. Online means the app checked in during the last 30 minutes."
        actions={<OfficeLiveRefresh />}
      />

      <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-4">
        <StatCard label="People" value={people.size} note="Accounts with a recorded session" />
        <StatCard
          label="Online now"
          value={onlinePeople.size}
          note="Signed-in sessions active in the last 30 minutes"
          tone={onlinePeople.size ? "success" : "info"}
        />
        <StatCard
          label="Computers"
          value={devices.length}
          note={`${onlineDevices} synced in the last 30 minutes`}
          tone={onlineDevices ? "success" : "info"}
        />
        <StatCard
          label="Live feedback"
          value={liveSurveys.length}
          note={licenceServerConfigured() ? "Questions currently pushed to the app" : "Backend not configured"}
          tone="primary"
        />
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
              : "Configure the Python backend to see feedback questions."}
          </Empty>
        )}
      </Panel>

      <Panel
        title="School offices"
        description="People with registered sessions appear as characters at their desks. Click a desk for account actions."
      >
        {schools.length ? (
          <div className="space-y-8">
            {schools.map((school) => (
              <section key={school.id} className="space-y-2">
                <h3 className="text-[14px] font-semibold text-ink">{school.name}</h3>
                <OfficeScene
                  people={school.people}
                  unassigned={school.unassignedComputers}
                  schoolCode={school.code}
                  schoolName={school.name}
                />
              </section>
            ))}
          </div>
        ) : (
          <Empty>No school sessions or registered computers are available to show yet.</Empty>
        )}
      </Panel>

      <Panel
        title="Recent sessions"
        description="The latest user sessions recorded by the Python backend."
      >
        {sessions.length === 0 ? (
          <Empty>No user sessions have registered yet.</Empty>
        ) : (
          <Table head={["Person", "School", "Device", "App", "Status", "Last seen"]}>
            {sessions.map((session) => (
              <Row key={session.id}>
                <Cell>
                  <span className="block text-[14px]">{session.userName || "Unnamed account"}</span>
                  <span className="block text-[12px] text-ink-faint">{session.email || "—"}</span>
                </Cell>
                <Cell className="text-[13px]">{session.schoolName || session.schoolCode || "—"}</Cell>
                <Cell className="text-[13px]">{session.device || "—"}</Cell>
                <Cell className="text-[13px]">{session.appVersion || "—"}</Cell>
                <Cell>
                  <Pill tone={session.active ? "active" : session.live ? "pending" : "neutral"}>
                    {session.active ? "online" : session.live ? "recent" : "offline"}
                  </Pill>
                </Cell>
                <Cell className="text-[13px]">
                  {session.lastSeenAt ? formatMoment(session.lastSeenAt) : "—"}
                </Cell>
              </Row>
            ))}
          </Table>
        )}
      </Panel>
    </div>
  );
}
