"use client";

import { useCallback, useEffect, useState, type FormEvent } from "react";

import { CopyIconButton } from "./copy-button";
import { Button, Field, Input, Notice, Panel } from "./ui";

interface TeamUser {
  id: string;
  email: string;
  fullName: string;
  permissions: string[];
  isOwner: boolean;
  isActive: boolean;
  hasPassword: boolean;
  lastLoginAt: string | null;
}

interface TeamInvite {
  id: string;
  email: string;
  fullName: string;
  permissions: string[];
  expiresAt: string;
}

interface Permission {
  id: string;
  label: string;
}

interface TeamData {
  users: TeamUser[];
  invites: TeamInvite[];
  permissionCatalog: Permission[];
}

export function TeamAccess() {
  const [data, setData] = useState<TeamData | null>(null);
  const [email, setEmail] = useState("");
  const [fullName, setFullName] = useState("");
  const [selected, setSelected] = useState<string[]>([]);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [inviteUrl, setInviteUrl] = useState("");
  const [busy, setBusy] = useState(false);

  const load = useCallback(async () => {
    const response = await fetch("/api/team", { cache: "no-store" });
    const payload = (await response.json().catch(() => ({}))) as TeamData & {
      error?: string;
    };
    if (!response.ok) throw new Error(payload.error ?? "Could not load team access.");
    setData(payload);
  }, []);

  useEffect(() => {
    let active = true;
    async function initialLoad() {
      try {
        const response = await fetch("/api/team", { cache: "no-store" });
        const payload = (await response.json().catch(() => ({}))) as TeamData & {
          error?: string;
        };
        if (!response.ok) throw new Error(payload.error ?? "Could not load team access.");
        if (active) setData(payload);
      } catch (cause) {
        if (active) {
          setError(cause instanceof Error ? cause.message : "Could not load team access.");
        }
      }
    }
    void initialLoad();
    return () => {
      active = false;
    };
  }, []);

  async function createInvite(event: FormEvent) {
    event.preventDefault();
    setBusy(true);
    setError("");
    setNotice("");
    try {
      const response = await fetch("/api/team", {
        method: "POST",
        headers: {
          "content-type": "application/json",
          "x-kontaa-csrf": csrfToken(),
        },
        body: JSON.stringify({ email, fullName, permissions: selected }),
        cache: "no-store",
      });
      const payload = (await response.json().catch(() => ({}))) as {
        error?: string;
        delivery?: string;
        acceptUrl?: string;
        devCode?: string;
      };
      if (!response.ok) throw new Error(payload.error ?? "Could not invite this person.");
      setNotice(
        payload.delivery === "email"
          ? "Invitation sent. They can accept it and set their own password from their email."
          : payload.devCode
            ? `Development-only invitation code: ${payload.devCode}. Production requires working SMTP delivery.`
            : "Invitation created. Configure backend SMTP delivery before inviting team members.",
      );
      setInviteUrl(payload.acceptUrl ?? "");
      setEmail("");
      setFullName("");
      setSelected([]);
      await load();
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : "Could not invite this person.");
    } finally {
      setBusy(false);
    }
  }

  async function updatePermissions(user: TeamUser, permissions: string[]) {
    setBusy(true);
    setError("");
    try {
      const response = await fetch(`/api/team/users/${encodeURIComponent(user.id)}/permissions`, {
        method: "PUT",
        headers: {
          "content-type": "application/json",
          "x-kontaa-csrf": csrfToken(),
        },
        body: JSON.stringify({ permissions }),
        cache: "no-store",
      });
      const payload = (await response.json().catch(() => ({}))) as { error?: string };
      if (!response.ok) throw new Error(payload.error ?? "Could not update permissions.");
      await load();
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : "Could not update permissions.");
    } finally {
      setBusy(false);
    }
  }

  async function deactivate(user: TeamUser) {
    if (!window.confirm(`Deactivate ${user.email}? Their current sessions will be revoked.`)) return;
    setBusy(true);
    setError("");
    try {
      const response = await fetch(`/api/team/users/${encodeURIComponent(user.id)}/deactivate`, {
        method: "POST",
        headers: { "x-kontaa-csrf": csrfToken() },
        cache: "no-store",
      });
      const payload = (await response.json().catch(() => ({}))) as { error?: string };
      if (!response.ok) throw new Error(payload.error ?? "Could not deactivate this account.");
      await load();
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : "Could not deactivate this account.");
    } finally {
      setBusy(false);
    }
  }

  async function revokeInvite(invite: TeamInvite) {
    setBusy(true);
    setError("");
    try {
      const response = await fetch(`/api/team/invites/${encodeURIComponent(invite.id)}`, {
        method: "DELETE",
        headers: { "x-kontaa-csrf": csrfToken() },
        cache: "no-store",
      });
      const payload = (await response.json().catch(() => ({}))) as { error?: string };
      if (!response.ok) throw new Error(payload.error ?? "Could not revoke this invitation.");
      await load();
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : "Could not revoke this invitation.");
    } finally {
      setBusy(false);
    }
  }

  if (!data) {
    return error ? <Notice tone="error">{error}</Notice> : <Notice>Loading team access…</Notice>;
  }

  return (
    <div className="space-y-6">
      {error ? <Notice tone="error">{error}</Notice> : null}
      {notice ? <Notice tone="neutral">{notice}</Notice> : null}
      {inviteUrl ? (
        <Notice tone="neutral">
          Share the acceptance link with the invitee; the verification code is delivered separately by email.{" "}
          <a className="font-semibold underline" href={inviteUrl}>
            Open invitation link
          </a>
        </Notice>
      ) : null}
      <Panel
        title="Invite a teammate"
        description="The invitation is verified by email. You choose the permissions; the invitee sets their own password."
      >
        <form onSubmit={createInvite} className="space-y-4">
          <div className="grid gap-3 sm:grid-cols-2">
            <Field label="Name">
              <Input value={fullName} onChange={(event) => setFullName(event.target.value)} />
            </Field>
            <Field label="Email">
              <Input
                type="email"
                value={email}
                onChange={(event) => setEmail(event.target.value)}
                required
              />
            </Field>
          </div>
          <fieldset>
            <legend className="mb-2 text-[13px] font-semibold">Permissions</legend>
            <div className="grid gap-2 sm:grid-cols-2 lg:grid-cols-3">
              {data.permissionCatalog.map((permission) => (
                <label key={permission.id} className="flex items-center gap-2 text-[13px] text-ink-soft">
                  <input
                    type="checkbox"
                    checked={selected.includes(permission.id)}
                    onChange={(event) =>
                      setSelected((current) =>
                        event.target.checked
                          ? [...current, permission.id]
                          : current.filter((value) => value !== permission.id),
                      )
                    }
                  />
                  {permission.label}
                </label>
              ))}
            </div>
          </fieldset>
          <Button type="submit" tone="primary" disabled={busy || selected.length === 0}>
            {busy ? "Working…" : "Send invitation"}
          </Button>
        </form>
      </Panel>

      <Panel title="Team accounts" description="Permission changes take effect immediately.">
        <div className="divide-y divide-divider">
          {data.users.map((user) => (
            <article key={user.id} className="space-y-3 py-4 first:pt-0 last:pb-0">
              <div className="flex flex-wrap items-center justify-between gap-2">
                <div>
                  <p className="font-semibold text-ink">{user.fullName || user.email}</p>
                  <div className="flex items-center gap-1.5 text-[12.5px] text-ink-faint">
                    <span>
                      {user.email}
                      {user.isOwner ? " · Owner" : user.isActive ? "" : " · Deactivated"}
                    </span>
                    <CopyIconButton text={user.email} label={`Copy ${user.email}`} />
                  </div>
                </div>
                {!user.isOwner && user.isActive ? (
                  <Button
                    tone="danger"
                    disabled={busy}
                    onClick={() => void deactivate(user)}
                  >
                    Deactivate
                  </Button>
                ) : null}
              </div>
              {user.isOwner ? (
                <p className="text-[12px] text-ink-faint">Owner permissions are fixed.</p>
              ) : (
                <div className="grid gap-2 sm:grid-cols-2 lg:grid-cols-3">
                  {data.permissionCatalog.map((permission) => (
                    <label key={permission.id} className="flex items-center gap-2 text-[13px] text-ink-soft">
                      <input
                        type="checkbox"
                        checked={user.permissions.includes(permission.id)}
                        disabled={!user.isActive || busy}
                        onChange={(event) =>
                          void updatePermissions(
                            user,
                            event.target.checked
                              ? [...user.permissions, permission.id]
                              : user.permissions.filter((value) => value !== permission.id),
                          )
                        }
                      />
                      {permission.label}
                    </label>
                  ))}
                </div>
              )}
            </article>
          ))}
        </div>
      </Panel>

      <Panel title="Pending invitations">
        {data.invites.length ? (
          <ul className="divide-y divide-divider">
            {data.invites.map((invite) => (
              <li key={invite.id} className="flex flex-wrap items-center justify-between gap-3 py-3 first:pt-0">
                <div>
                  <p className="font-medium text-ink">{invite.fullName || invite.email}</p>
                  <div className="flex items-center gap-1.5 text-[12px] text-ink-faint">
                    <span>
                      {invite.email} · expires {new Date(invite.expiresAt).toLocaleDateString()}
                    </span>
                    <CopyIconButton text={invite.email} label={`Copy ${invite.email}`} />
                  </div>
                </div>
                <Button disabled={busy} onClick={() => void revokeInvite(invite)}>
                  Revoke
                </Button>
              </li>
            ))}
          </ul>
        ) : (
          <p className="text-[13px] text-ink-faint">No pending invitations.</p>
        )}
      </Panel>
    </div>
  );
}

function csrfToken(): string {
  const cookie = document.cookie.match(/(?:^|; )kontaa_csrf=([^;]*)/);
  return cookie ? decodeURIComponent(cookie[1]) : "";
}
