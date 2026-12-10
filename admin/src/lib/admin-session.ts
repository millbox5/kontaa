import { cookies } from "next/headers";

import { backendAdminRequest } from "./admin-backend";
import { SESSION_COOKIE, openSession } from "./session";

export interface AdminAccount {
  id: string;
  email: string;
  fullName: string;
  permissions: string[];
  isOwner: boolean;
  isActive: boolean;
  hasPassword: boolean;
  lastLoginAt: string | null;
}

export async function currentAdminAccount(): Promise<AdminAccount> {
  const { token } = await currentAdminToken();
  const result = await backendAdminRequest("/api/v1/admin/auth/me", { token });
  const payload = result.data as { account?: AdminAccount };
  if (!payload.account) throw new Error("The backend did not return the Admin account.");
  return payload.account;
}

export async function currentAdminToken(): Promise<{ token: string }> {
  const store = await cookies();
  const session = openSession(store.get(SESSION_COOKIE)?.value);
  if (!session) throw new Error("Sign in to use the control panel.");
  return { token: session.token };
}
