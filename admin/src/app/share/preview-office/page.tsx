import { OfficeScene } from "@/components/office-scene";
import { Panel } from "@/components/ui";
import type { OfficeComputer, OfficePerson } from "@/lib/office";

const seen = "2026-12-10T09:42:00.000Z";

function computer(id: string, label: string, online: boolean): OfficeComputer {
  return { id, installId: `install-${id}`, label, appVersion: "1.4.2", lastSeenAt: seen, online };
}

const people: OfficePerson[] = [
  { id: "u1", name: "Amina Yusuf", email: "amina@greenfield.school", role: "Head teacher", accountStatus: "enabled", enabled: true, online: true, computers: [computer("c1", "Staffroom laptop", true)] },
  { id: "u2", name: "Daniel Mwangi", email: "daniel@greenfield.school", role: "Store keeper", accountStatus: "enabled", enabled: true, online: true, computers: [computer("c2", "Store desktop", true), computer("c3", "Back office PC", false)] },
  { id: "u3", name: "Grace Okafor", email: "grace@greenfield.school", role: "Bursar", accountStatus: "enabled", enabled: true, online: false, computers: [computer("c4", "Office laptop", false)] },
  { id: "u4", name: "Samuel Otieno", email: "samuel@greenfield.school", role: "Lab assistant", accountStatus: "enabled", enabled: true, online: true, computers: [] },
  { id: "u5", name: "Fatima Bello", email: "fatima@greenfield.school", role: "Librarian", accountStatus: "disabled", enabled: false, online: false, computers: [computer("c5", "Library PC", false)] },
  { id: "u6", name: "Peter Njoroge", email: "peter@greenfield.school", role: "ICT teacher", accountStatus: "enabled", enabled: true, online: false, computers: [computer("c6", "Computer lab 1", false)] },
  { id: "u7", name: "Zainab Ali", email: "zainab@greenfield.school", role: "Deputy head", accountStatus: "enabled", enabled: true, online: true, computers: [computer("c7", "Deputy office", true)] },
  { id: "u8", name: "Josephine Wanjiku", email: "josephine@greenfield.school", role: "Reception", accountStatus: "enabled", enabled: true, online: false, computers: [computer("c8", "Front desk", false)] },
];

const unassigned = [computer("c9", "Spare laptop", true)];

export default async function Page({ searchParams }: { searchParams: Promise<{ theme?: string }> }) {
  const { theme = "app" } = await searchParams;
  return (
    <main className="min-h-screen bg-canvas p-6">
      <script dangerouslySetInnerHTML={{ __html: `try{document.documentElement.dataset.theme=${JSON.stringify(theme)}}catch(e){}` }} />
      <div className="mx-auto max-w-5xl">
        <Panel title="Greenfield Academy" description="GFS-001 · 8 people · 10 computers">
          <OfficeScene people={people} unassigned={unassigned} schoolCode="GFS-001" schoolName="Greenfield Academy" />
        </Panel>
      </div>
    </main>
  );
}
