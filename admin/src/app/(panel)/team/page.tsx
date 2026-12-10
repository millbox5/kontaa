import { PageHeader } from "@/components/ui";
import { TeamAccess } from "@/components/team-access";

export const metadata = { title: "Team access" };

export default function TeamPage() {
  return (
    <div className="space-y-6">
      <PageHeader
        eyebrow="Administration"
        title="Team access"
        description="Invite trusted teammates and give each person only the control-panel access they need."
      />
      <TeamAccess />
    </div>
  );
}
