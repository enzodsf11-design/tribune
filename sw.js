/* Garde l'appli sur le téléphone pour qu'elle s'ouvre vite, même avec peu de réseau. Rien de privé n'est gardé ici. */
const V='tribune-9',SOCLE=['./','config.js','lib/supabase.js','lib/archivo.woff2','manifest.webmanifest','icones/180.png','matchs/teams.csv','matchs/venues.csv','matchs/leagues.csv','matchs/photos.csv'];
self.addEventListener('install',e=>e.waitUntil(caches.open(V).then(c=>c.addAll(SOCLE.map(u=>new Request(u,{cache:'reload'})))).then(()=>self.skipWaiting())));
self.addEventListener('activate',e=>e.waitUntil(caches.keys().then(k=>Promise.all(k.filter(x=>x!==V).map(x=>caches.delete(x)))).then(()=>self.clients.claim())));
const garder=(q,r)=>{if(r.ok&&r.status===200){const k=r.clone();caches.open(V).then(c=>c.put(q,k)).catch(()=>{})}return r};
self.addEventListener('fetch',e=>{const q=e.request,u=new URL(q.url);if(q.method!=='GET'||!u.href.startsWith(self.registration.scope))return;
 const p=u.href.slice(self.registration.scope.length);
 if(q.mode==='navigate'||p===''||p==='config.js')return e.respondWith(Promise.race([fetch(q).then(r=>garder(q.mode==='navigate'?'./':q,r)),new Promise((_,n)=>setTimeout(n,4000))]).catch(async()=>await caches.match(q.mode==='navigate'?'./':q)||fetch(q)));
 if(/^(photos|lib|icones|ecussons)\//.test(p))return e.respondWith(caches.match(q).then(r=>r||fetch(q).then(x=>garder(q,x))));
 if(/^(matchs|buts)\//.test(p)||p==='manifest.webmanifest')e.respondWith(caches.match(q).then(r=>{const f=fetch(q).then(x=>garder(q,x));if(r){f.catch(()=>{});return r}return f}))});
