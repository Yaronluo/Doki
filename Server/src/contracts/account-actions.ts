import { z } from "zod";
export const bindingSchema = z.string().regex(/^[1-9][0-9]*:[1-9][0-9]*$/).max(60);
export const accountActionSchema = z.object({
  eventId: z.uuid(), binding: bindingSchema,
  entity: z.string().regex(/^(subject|episode):[1-9][0-9]*$/).max(40),
  expectedRevision: z.string().regex(/^(0|[1-9][0-9]*)$/).max(18),
  value: z.number().int().min(0).max(5)
}).strict().refine(x => x.entity.startsWith("subject:") ? x.value >= 1 : x.value <= 1);
export const settingsBackupSchema = z.object({
  version: z.literal(1), appearance: z.enum(["system","light","dark"]),
  bangumiRoute: z.enum(["auto","official","encrypted","custom","mirror"]),
  customRoot: z.string().max(512).refine(s => {
    if(!s)return true;
    try { const u=new URL(s.includes("://")?s:`https://${s}`);return u.hostname.includes(".")&&u.pathname==="/"&&u.protocol==="https:"&&!u.username&&!u.password&&!u.search&&!u.hash; } catch{return false;}
  }),
  artworkBudgetMB: z.union([z.literal(128),z.literal(256),z.literal(512)])
}).strict();
export type AccountAction = z.infer<typeof accountActionSchema>;
export const accountActionResultSchema = z.object({revision:z.string().regex(/^[1-9][0-9]*$/)});
export const accountSyncPageSchema = z.object({
  data:z.array(z.object({binding:bindingSchema,entity:z.string(),revision:z.string(),value:z.number().int(),cursor:z.string()})).max(100),
  cursor:z.string().regex(/^(0|[1-9][0-9]*)$/),hasMore:z.boolean(),
  pending:z.array(z.object({entity:z.string(),status:z.enum(["pending","failed"]),error_code:z.string().nullable()}))
});
