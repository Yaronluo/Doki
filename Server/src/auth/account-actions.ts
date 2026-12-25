import type { Pool, PoolClient } from "pg";
import { AuthService } from "./service.js";
import { ApiHttpError } from "../api/errors.js";
import type { AccountAction } from "../contracts/account-actions.js";
const changed=()=>new ApiHttpError({statusCode:409,code:"ACCOUNT_CHANGED",message:"账号已变化，请重新确认操作。",retryable:false});
const conflict=()=>new ApiHttpError({statusCode:409,code:"SYNC_CONFLICT",message:"另一设备已修改，请选择保留哪份状态。",retryable:false});
export class AccountActions {
  readonly active=new Map<string,Promise<void>>();
  constructor(readonly pool:Pool,readonly auth:AuthService){}
  async binding(user:string, query: Pool | PoolClient = this.pool) {
    const r=(await query.query("SELECT c.access_token_encrypted,c.revision,s.payload AS profile FROM oauth_credential c JOIN upstream_snapshot s ON s.user_id=c.user_id AND s.entity_type='bangumi_profile' AND s.entity_id='self' WHERE c.user_id=$1 AND c.provider='bangumi'",[user])).rows[0];
    if(!r)throw changed();
    const c={encrypted:String(r.access_token_encrypted),revision:String(r.revision),profile:r.profile as {id:number}};
    return {credential:c,binding:`${c.profile.id}:${c.revision}`};
  }
  async submit(user:string,input:AccountAction){
    const client=await this.pool.connect();
    try {
      await client.query("BEGIN");
      await client.query("SELECT pg_advisory_xact_lock(hashtextextended($1,0))",[user]);
      // Lock credential against unlink/re-login throughout acceptance.
      await client.query("SELECT revision FROM oauth_credential WHERE user_id=$1 AND provider='bangumi' FOR SHARE",[user]);
      const current=await this.binding(user,client); if(current.binding!==input.binding)throw changed();
      const receipt=(await client.query("SELECT * FROM account_action_receipt WHERE user_id=$1 AND event_id=$2",[user,input.eventId])).rows[0];
      if(receipt){
        if(receipt.binding!==input.binding||receipt.entity!==input.entity||receipt.value!==input.value)throw conflict();
        await client.query("COMMIT");return {revision:String(receipt.revision)};
      }
      const old=(await client.query("SELECT revision FROM account_action WHERE user_id=$1 AND binding=$2 AND entity=$3",[user,input.binding,input.entity])).rows[0];
      if(String(old?.revision??0)!==input.expectedRevision)throw conflict();
      const revision=(BigInt(input.expectedRevision)+1n).toString();
      await client.query(`INSERT INTO account_action(user_id,binding,entity,revision,value,status) VALUES($1,$2,$3,$4,$5,'pending')
        ON CONFLICT(user_id,binding,entity) DO UPDATE SET revision=excluded.revision,value=excluded.value,status='pending',attempts=0,retry_at=now(),error_code=NULL`,[user,input.binding,input.entity,revision,input.value]);
      await client.query("INSERT INTO account_action_receipt(user_id,event_id,binding,entity,value,revision) VALUES($1,$2,$3,$4,$5,$6)",[user,input.eventId,input.binding,input.entity,input.value,revision]);
      await client.query("INSERT INTO user_sync_clock(user_id) VALUES($1) ON CONFLICT DO NOTHING",[user]);
      const clock=(await client.query("UPDATE user_sync_clock SET revision=revision+1 WHERE user_id=$1 RETURNING revision",[user])).rows[0].revision;
      await client.query("INSERT INTO sync_change(user_id,revision,entity_type,entity_id,operation,payload) VALUES($1,$2,'account_action',$3,'upsert',$4)",[user,clock,input.entity,JSON.stringify({binding:input.binding,entity:input.entity,revision,value:input.value})]);
      await client.query("COMMIT"); return {revision};
    }catch(error){await client.query("ROLLBACK");throw error;}finally{client.release();}
  }
  async changes(user:string,binding:string,cursor:string){
    if((await this.binding(user)).binding!==binding)throw changed();
    const data=(await this.pool.query(`SELECT revision::text AS cursor,payload FROM sync_change WHERE user_id=$1 AND revision>$2 AND entity_type='account_action' AND payload->>'binding'=$3 ORDER BY revision LIMIT 100`,[user,cursor,binding])).rows;
    const pending=(await this.pool.query("SELECT entity,status,error_code FROM account_action WHERE user_id=$1 AND binding=$2 AND status!='succeeded'",[user,binding])).rows;
    return {data:data.map(r=>({...r.payload,cursor:r.cursor})),cursor:data.at(-1)?.cursor??cursor,hasMore:data.length===100,pending};
  }
  drain(user:string):Promise<void>{
    const active=this.active.get(user);if(active)return active;
    const task=this.sendPending(user).finally(()=>this.active.delete(user));this.active.set(user,task);return task;
  }
  async sendPending(user:string){
    for(let count=0;count<8;count++){
      const client=await this.pool.connect();
      try{
        await client.query("BEGIN");await client.query("SELECT pg_advisory_xact_lock(hashtextextended($1,0))",[user]);
        await client.query("SELECT revision FROM oauth_credential WHERE user_id=$1 AND provider='bangumi' FOR SHARE",[user]);
        const current=await this.binding(user,client);
        const row=(await client.query("SELECT * FROM account_action WHERE user_id=$1 AND binding=$2 AND status='pending' AND retry_at<=now() ORDER BY retry_at LIMIT 1 FOR UPDATE",[user,current.binding])).rows[0];
        if(!row){await client.query("COMMIT");return;}
        const [kind,id]=String(row.entity).split(":");
        const url=kind==="subject"?`https://api.bgm.tv/v0/users/-/collections/${id}`:`https://api.bgm.tv/v0/users/-/collections/-/episodes/${id}`;
        let status=0;
        try {
          const result=await this.auth.collectionsTransport.fetch(url,{method:kind==="subject"?"POST":"PUT",maxRedirects:0,headers:{Authorization:`Bearer ${this.auth.decrypt(current.credential.encrypted)}`,"Content-Type":"application/json","User-Agent":"Doki/0.2 (personal tvOS Hub)"},body:JSON.stringify({type:kind==="subject"?row.value:(row.value?2:0)})});
          status=result.response.status;
          await result.response.body?.cancel();
        }catch{/* transport details can contain credentials; persist a code only */}
        const ok=status>=200&&status<300, permanent=status>=400&&status<500&&status!==429;
        await client.query("UPDATE account_action SET status=$4,attempts=attempts+1,retry_at=now()+make_interval(secs=>$5),error_code=$6 WHERE user_id=$1 AND binding=$2 AND entity=$3",[user,current.binding,row.entity,ok?"succeeded":(permanent?"failed":"pending"),Math.min(3600,30*2**Math.min(row.attempts,7)),ok?null:(status===401?"BGM_SESSION_EXPIRED":(status===429?"RATE_LIMITED":"UPSTREAM_UNAVAILABLE"))]);
        await client.query("COMMIT");if(!ok)return;
      }catch(error){await client.query("ROLLBACK");throw error;}finally{client.release();}
    }
  }
}
