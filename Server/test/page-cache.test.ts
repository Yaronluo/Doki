import { describe,it,expect } from "vitest";
import { randomUUID } from "node:crypto";
import { resolve } from "node:path";
import { rm,writeFile,mkdir } from "node:fs/promises";
import { cachedProvider } from "../src/providers/page-cache.js";
import type { MediaProvider } from "../src/providers/types.js";
describe("Provider page cache",()=>{
  it("reuses search pages across restart and rule revisions invalidate them; resolves remain live",async()=>{
    const directory=resolve("../.local/artifacts/INFRA-001/provider-tests",randomUUID());
    let searches=0,resolves=0;
    const provider={descriptor:{id:"fixture",name:"自造",sourceOrigin:"https://example.com",ruleCommit:"v1",snapshotSha256:"fixture"},capabilities:{search:true,episodeList:true,resolve:true,browserRequired:false},
      async search(){searches++;return[{providerId:"fixture",sourceSubjectKey:"a",name:"self-made",pageUrl:"https://example.com/a"}];},async listEpisodes(){return[];},async resolve(){resolves++;return{};}} as unknown as MediaProvider;
    const context={requestId:"fixture"};
    try{
      const first=cachedProvider(provider,directory);
      await Promise.all([first.search("a",context),first.search("a",context)]);expect(searches).toBe(1);
      await cachedProvider(provider,directory).search("a",context);expect(searches).toBe(1);
      provider.descriptor.ruleCommit; // replacement descriptors do not mutate a live cache identity
      const updated={...provider,descriptor:{...provider.descriptor,ruleCommit:"v2"}};
      await cachedProvider(updated,directory).search("a",context);expect(searches).toBe(2);
      await first.resolve({} as never,context);await first.resolve({} as never,context);expect(resolves).toBe(2);
    }finally{await rm(directory,{recursive:true,force:true});}
  });
  it("a cache write failure never blocks a successful provider response",async()=>{
    const file=resolve("../.local/artifacts/INFRA-001/provider-tests",randomUUID());
    await mkdir(resolve(file,".."),{recursive:true});await writeFile(file,"not a directory");
    const provider={descriptor:{id:"fixture",ruleCommit:"v1",snapshotSha256:"fixture"},capabilities:{},async search(){return[];}} as unknown as MediaProvider;
    try{expect(await cachedProvider(provider,file).search("a",{requestId:"fixture"})).toEqual([]);}finally{await rm(file,{force:true});}
  });
});
