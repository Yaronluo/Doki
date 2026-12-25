import { createHash,randomUUID } from "node:crypto";
import { mkdir,readFile,writeFile,rename,readdir,stat,unlink } from "node:fs/promises";
import { resolve,join } from "node:path";
import type { MediaProvider, ProviderRequestContext, SourceSubject } from "./types.js";
/** Only search/episode pages; never persist resolved URLs, cookies or relay sessions. */
export function cachedProvider(provider:MediaProvider,directory=resolve(".local/provider-pages")):MediaProvider {
  const pending=new Map<string,Promise<unknown>>();
  async function remember<T>(key:string,context:ProviderRequestContext,load:()=>Promise<T>):Promise<T>{
    context.signal?.throwIfAborted();
    const identity=[provider.descriptor.id,provider.descriptor.ruleCommit,provider.descriptor.snapshotSha256,key].join("|");
    const name=createHash("sha256").update(identity).digest("hex"),file=join(directory,name);
    try{const saved=JSON.parse(await readFile(file,"utf8"));if(saved.version===1&&Date.now()-saved.saved<900000)return saved.data as T;}catch{}
    const shared=pending.get(name);if(shared)return shared as Promise<T>;
    const task=(async()=>{
      const data=await load();
      // Successful empty pages get a shorter TTL; a network error is never a negative hit.
      const saved=Date.now()-(Array.isArray(data)&&data.length===0?840000:0);
      const text=JSON.stringify({version:1,saved,data});
      try { if(Buffer.byteLength(text)<2*1024*1024){
        await mkdir(directory,{recursive:true});const temp=file+"."+randomUUID()+".tmp";
        try{await writeFile(temp,text,{mode:0o600});await rename(temp,file);}finally{await unlink(temp).catch(()=>undefined);}
        const entries=await Promise.all((await readdir(directory)).filter(x=>/^[a-f0-9]{64}$/.test(x)).map(async name=>({name,...await stat(join(directory,name))})));
        let size=entries.reduce((n,e)=>n+e.size,0), count=entries.length;
        for(const e of entries.sort((a,b)=>a.mtimeMs-b.mtimeMs)){if(count<=128&&size<=16*1024*1024)break;await unlink(join(directory,e.name)).catch(()=>undefined);size-=e.size;count--;}
      }
      } catch { /* A rebuildable cache cannot block playback. */ }
      return data;
    })().finally(()=>pending.delete(name));pending.set(name,task);return task;
  }
  return {...provider,descriptor:provider.descriptor,capabilities:provider.capabilities,
    search:(query,context)=>remember("search:"+query.normalize("NFKC").trim(),context,()=>provider.search(query,{requestId:context.requestId,signal:AbortSignal.timeout(15000)})),
    listEpisodes:(subject:SourceSubject,context)=>remember("episodes:"+subject.sourceSubjectKey,context,()=>provider.listEpisodes(subject,{requestId:context.requestId,signal:AbortSignal.timeout(15000)})),
    resolve:(episode,context)=>provider.resolve(episode,context)};
}
