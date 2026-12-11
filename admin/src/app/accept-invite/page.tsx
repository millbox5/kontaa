import Image from "next/image";

import { AcceptInviteForm } from "@/components/accept-invite-form";

export const metadata = { title: "Accept invitation" };

export default async function AcceptInvitePage({
  searchParams,
}: {
  searchParams: Promise<{ challenge?: string }>;
}) {
  const { challenge } = await searchParams;
  return (
    <main className="canvas-glow flex min-h-screen items-center justify-center p-4">
      <div className="w-full max-w-md rounded-[20px] bg-surface shadow-pop ring-1 ring-card-bd">
        <header className="flex items-center gap-3 px-6 pt-7 pb-2">
          <Image src="/logo.png" alt="" width={35} height={40} className="h-10 w-auto" aria-hidden />
          <div>
            <h1 className="text-[22px] font-bold leading-tight">Accept invitation</h1>
            <p className="text-[13px] text-ink-soft">Create your Kontaa Admin account.</p>
          </div>
        </header>
        <AcceptInviteForm challengeId={challenge ?? ""} />
      </div>
    </main>
  );
}
