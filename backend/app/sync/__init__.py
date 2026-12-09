"""Python port of the PocketBase sync adapter (pb_hooks/sync.js + approvals.js).

The Flutter app is offline-first and keeps its own UUIDs; every synced row is
keyed by that UUID, and relations hold other rows' UUIDs directly. PocketBase
translated between those UUIDs and its own record ids — this port does not need
to, because the tables here use the app's UUID as the primary key. What it does
replicate exactly is the server-side authority PocketBase held: permission and
staff enforcement, cost hiding, approval-chain recompute, dedup by natural key,
soft deletes, and cursor-based delta pull.
"""
