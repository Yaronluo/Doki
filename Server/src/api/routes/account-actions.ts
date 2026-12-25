import type { FastifyInstance, FastifyRequest } from "fastify";
import type { Pool } from "pg";
import { z } from "zod";
import { AuthService } from "../../auth/service.js";
import { AccountActions } from "../../auth/account-actions.js";
import { accountActionSchema, bindingSchema, settingsBackupSchema, accountSyncPageSchema, accountActionResultSchema } from "../../contracts/account-actions.js";
import { ApiHttpError } from "../errors.js";
export function registerAccountActions(app:FastifyInstance,auth:AuthService,pool:Pool){
  const actions=new AccountActions(pool,auth);
  const user=(r:FastifyRequest)=>auth.deviceUser(r.headers.authorization?.startsWith("Bearer ")?r.headers.authorization.slice(7):undefined);
  app.post("/v1/account/actions",async request=>{
    const owner=await user(request);const result=await actions.submit(owner,accountActionSchema.parse(request.body));
    void actions.drain(owner).catch(()=>undefined);return accountActionResultSchema.parse(result);
  });
  app.post("/v1/account/retry",async request=>{
    const owner=await user(request),input=z.object({binding:bindingSchema}).strict().parse(request.body);
    if((await actions.binding(owner)).binding!==input.binding)throw new ApiHttpError({statusCode:409,code:"ACCOUNT_CHANGED",message:"账号已变化",retryable:false});
    await pool.query("UPDATE account_action SET status='pending',retry_at=now(),attempts=0,error_code=NULL WHERE user_id=$1 AND binding=$2 AND status='failed'",[owner,input.binding]);
    void actions.drain(owner).catch(()=>undefined);return {saved:true};
  });
  app.get("/v1/account/sync",async request=>{
    const owner=await user(request);
    const q=z.object({binding:bindingSchema,cursor:z.string().regex(/^(0|[1-9][0-9]*)$/).max(18).default("0")}).parse(request.query);
    return accountSyncPageSchema.parse(await actions.changes(owner,q.binding,q.cursor));
  });
  app.put("/v1/account/settings-backup",async request=>{
    const owner=await user(request), backup=settingsBackupSchema.parse(request.body);
    await pool.query("INSERT INTO upstream_snapshot(user_id,entity_type,entity_id,payload) VALUES($1,'settings_backup','self',$2) ON CONFLICT(user_id,entity_type,entity_id) DO UPDATE SET payload=excluded.payload,fetched_at=now()",[owner,JSON.stringify(backup)]);
    return {saved:true};
  });
  app.get("/v1/account/settings-backup",async request=>{
    const owner=await user(request);const row=(await pool.query("SELECT payload FROM upstream_snapshot WHERE user_id=$1 AND entity_type='settings_backup' AND entity_id='self'",[owner])).rows[0];
    if(!row)throw new ApiHttpError({statusCode:404,code:"BACKUP_NOT_FOUND",message:"尚无设置备份",retryable:false});
    return settingsBackupSchema.parse(row.payload);
  });
  // Browser actions reuse the existing owner session and CSRF token.
  const cookie=(r:FastifyRequest)=>r.headers.cookie?.split(";").map(x=>x.trim()).find(x=>x.startsWith("doki_owner="))?.slice(11);
  app.get("/settings-backup",async(request,reply)=>{
    const token=cookie(request);const owner=await auth.webUser(token);
    const row=(await pool.query("SELECT payload FROM upstream_snapshot WHERE user_id=$1 AND entity_type='settings_backup' AND entity_id='self'",[owner])).rows[0];
    reply.header("cache-control","no-store").header("content-disposition",'attachment; filename="doki-settings.json"');
    return settingsBackupSchema.parse(row?.payload);
  });
  app.post("/settings-backup",async(request,reply)=>{
    const token=cookie(request);const owner=await auth.webUser(token);
    const body=z.object({csrf:z.string(),backup:z.string().max(4096)}).parse(request.body);
    if(!token||!auth.validCsrf(token,body.csrf)||request.headers["sec-fetch-site"]==="cross-site"||
       (request.headers.origin&&request.headers.origin!==`${request.protocol}://${request.headers.host}`))throw new ApiHttpError({statusCode:403,code:"HUB_BROWSER_FORBIDDEN",message:"请从 Hub 管理页导入",retryable:false});
    const backup=settingsBackupSchema.parse(JSON.parse(body.backup));
    await pool.query("INSERT INTO upstream_snapshot(user_id,entity_type,entity_id,payload) VALUES($1,'settings_backup','self',$2) ON CONFLICT(user_id,entity_type,entity_id) DO UPDATE SET payload=excluded.payload,fetched_at=now()",[owner,JSON.stringify(backup)]);
    return reply.redirect("/",303);
  });
  const timer=setInterval(()=>{void pool.query("SELECT DISTINCT user_id FROM account_action WHERE status='pending' AND retry_at<=now() LIMIT 4").then(rows=>Promise.all(rows.rows.map(r=>actions.drain(String(r.user_id)).catch(()=>undefined)))).catch(()=>undefined);},15000);
  timer.unref();
  app.addHook("onClose",async()=>{clearInterval(timer);await Promise.allSettled(actions.active.values());});
}
