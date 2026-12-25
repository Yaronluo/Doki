import { createApp } from "../src/api/app.js";
import { testConfig } from "./helpers/test-config.js";
import { hash } from "../src/auth/store.js";
import { afterAll,beforeAll,describe,it,expect } from "vitest";
import { Pool } from "pg";
import { randomUUID } from "node:crypto";
import { runMigrations } from "../src/db/migrations.js";
import { PgAuthStore } from "../src/auth/store.js";
import { AuthService } from "../src/auth/service.js";
import { AccountActions } from "../src/auth/account-actions.js";
import { accountActionSchema,settingsBackupSchema } from "../src/contracts/account-actions.js";
import type { FetchTransport } from "../src/providers/types.js";
const url=process.env.TEST_DATABASE_URL;
describe.skipIf(!url)("Durable account intentions",()=>{
  const schema="infra_"+randomUUID().replaceAll("-","");
  let admin:Pool,pool:Pool,auth:AuthService,actions:AccountActions,user:string;
  const writes:{url:string;body:string}[]=[];
  let status=204;
  beforeAll(async()=>{
    admin=new Pool({connectionString:url});await admin.query(`CREATE SCHEMA ${schema}`);
    pool=new Pool({connectionString:url,options:`-c search_path=${schema},public`,max:4});await runMigrations(pool);
    const store=new PgAuthStore(pool);user=await store.createOwner();
    const transport:FetchTransport={async fetch(url,options){writes.push({url,body:options.body??""});return{response:new Response(null,{status}),finalUrl:new URL(url)};},async readText(response){return response.text();}};
    auth=new AuthService(store,Buffer.alloc(32,17),undefined,transport);
    await store.saveCredential(user,auth.encrypt("self-made-fixture-never-a-real-token"),{id:42,username:"fixture",nickname:"自造"});actions=new AccountActions(pool,auth);
  });
  afterAll(async()=>{await pool?.end();await admin?.query(`DROP SCHEMA ${schema} CASCADE`);await admin?.end();});
  const input=(entity:string,value:number,revision="0")=>accountActionSchema.parse({eventId:randomUUID(),binding:"42:1",entity,value,expectedRevision:revision});
  it("serializes competing writes and deduplicates a replay after a newer intention",async()=>{
    const first=input("episode:1",1), other=input("episode:1",0);
    const results=await Promise.allSettled([actions.submit(user,first),actions.submit(user,other)]);
    expect(results.filter(x=>x.status==="fulfilled")).toHaveLength(1);
    const winner=results[0]?.status==="fulfilled"?first:other;
    await actions.submit(user,input("episode:1",0,"1"));
    expect(await actions.submit(user,winner)).toEqual({revision:"1"});
    await actions.drain(user);
    expect(writes.at(-1)).toEqual({url:"https://api.bgm.tv/v0/users/-/collections/-/episodes/1",body:'{"type":0}'});
  });
  it("pages by committed cursor without losing simultaneous entity writes",async()=>{
    await Promise.all([actions.submit(user,input("subject:2",3)),actions.submit(user,input("subject:3",1))]);
    const page=await actions.changes(user,"42:1","0");
    expect(page.data.map(x=>x.entity)).toEqual(expect.arrayContaining(["subject:2","subject:3"]));
    expect((await actions.changes(user,"42:1",page.cursor)).data).toEqual([]);
  });
  it("retains upstream failures in persistent storage and retries safely after restart",async()=>{
    status=429;await actions.submit(user,input("subject:4",3));await actions.drain(user);
    const row=(await pool.query("SELECT * FROM account_action WHERE user_id=$1 AND entity='subject:4'",[user])).rows[0];
    expect(row.status).toBe("pending");
    await pool.query("UPDATE account_action SET retry_at=now() WHERE user_id=$1",[user]);status=204;
    await new AccountActions(pool,auth).drain(user);
    expect((await pool.query("SELECT status FROM account_action WHERE user_id=$1 AND entity='subject:4'",[user])).rows[0].status).toBe("succeeded");
  });
  it("requires device authentication and round-trips a credential-free settings backup",async()=>{
    const token="self-made-device-token-for-route-test";
    await pool.query("INSERT INTO device(user_id,name,token_hash) VALUES($1,'fixture TV',$2)",[user,hash(token)]);
    const app=createApp({config:testConfig(),readiness:{} as never,authService:auth});
    try{
      expect((await app.inject({method:"GET",url:"/v1/account/settings-backup"})).statusCode).toBe(401);
      const headers={authorization:`Bearer ${token}`};
      const backup={version:1,appearance:"dark",bangumiRoute:"custom",customRoot:"bgm.example.com",artworkBudgetMB:128};
      expect((await app.inject({method:"PUT",url:"/v1/account/settings-backup",headers,payload:backup})).statusCode).toBe(200);
      expect((await app.inject({method:"GET",url:"/v1/account/settings-backup",headers})).json()).toEqual(backup);
      expect((await app.inject({method:"PUT",url:"/v1/account/settings-backup",headers,payload:{...backup,token:"not-allowed"}})).statusCode).toBe(400);
      const body=input("subject:100",3);
      expect((await app.inject({method:"POST",url:"/v1/account/actions",headers,payload:body})).json()).toEqual({revision:"1"});
      const response=await app.inject({method:"GET",url:"/v1/account/sync?binding=42:1&cursor=0",headers});
      expect(response.statusCode).toBe(200);expect(response.json().data.some((r:{entity:string})=>r.entity==="subject:100")).toBe(true);
    }finally{await app.close();}
  });
  it("never sends old-account intentions after credential replacement",async()=>{
    await actions.submit(user,input("subject:5",3));
    await auth.store.saveCredential(user,auth.encrypt("self-made-replacement-token"),{id:99,username:"other-fixture",nickname:"自造"});
    const before=writes.length;await actions.drain(user);expect(writes.length).toBe(before);
    await expect(actions.submit(user,input("subject:6",3))).rejects.toMatchObject({code:"ACCOUNT_CHANGED"});
  });
});
describe("Backup boundaries",()=>{
  it("rejects credentials, incompatible settings and credential-bearing roots",()=>{
    const backup={version:1,appearance:"system",bangumiRoute:"auto",customRoot:"",artworkBudgetMB:256};
    expect(settingsBackupSchema.safeParse(backup).success).toBe(true);
    expect(settingsBackupSchema.safeParse({...backup,token:"secret"}).success).toBe(false);
    expect(settingsBackupSchema.safeParse({...backup,customRoot:"https://user:password@example.com"}).success).toBe(false);
    expect(settingsBackupSchema.safeParse({...backup,version:2}).success).toBe(false);
  });
});
