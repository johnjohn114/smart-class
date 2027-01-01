(function(){
'use strict';
const esc=s=>String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
async function assertDownloadAvailable(){
 if(typeof MAINTENANCE_FEATURE_ENABLED==='undefined'||MAINTENANCE_FEATURE_ENABLED!==true)return true;
 let client=window.MaintenanceClient;
 if(!client){
  const script=document.createElement('script');
  script.src=new URL('maintenance-client.js?v=0.1.2',window.location.href).href;
  await new Promise((resolve,reject)=>{
   script.addEventListener('load',resolve,{once:true});
   script.addEventListener('error',()=>reject(new Error('維護狀態服務載入失敗，已暫停下載。')),{once:true});
   document.head.appendChild(script);
  });
  client=window.MaintenanceClient;
 }
 if(!client||typeof client.assertAvailable!=='function'){
  throw new Error('維護狀態服務尚未就緒，已暫停下載。');
 }
 await client.assertAvailable('downloads_app');
 return true;
}
async function loadReleases(){
 if(typeof SUPABASE_URL==='undefined'||typeof SUPABASE_ANON_KEY==='undefined')return [];
 const r=await fetch(SUPABASE_URL+'/rest/v1/app_releases?select=id,version_code,version_name,release_notes,apk_url,published,published_at,created_at&published=eq.true&order=version_code.desc',{headers:{apikey:SUPABASE_ANON_KEY}});
 if(!r.ok)throw new Error('無法讀取更新紀錄（HTTP '+r.status+'）。');
 return await r.json();
}
function render(rows){
 const list=document.getElementById('appReleaseList');if(!list)return;
 list.innerHTML=rows.length?rows.map(x=>'<article class="notice"><div class="date">📅 '+esc((x.published_at||x.created_at||'').slice(0,10))+'</div><h3>版本 '+esc(x.version_name)+'</h3><p>'+esc(x.release_notes||'').replace(/\\n/g,'<br>')+'</p><button class="btn secondary" type="button" data-app-release-download="'+esc(x.apk_url)+'">⬇️ 下載此版本 APK</button></article>').join(''):'<div class="empty">目前還沒有已發布的 App 更新。</div>';
 const latest=rows[0];const v=document.getElementById('appCurrentVersion');if(v&&window.AndroidApp&&AndroidApp.getVersionName)v.textContent='目前安裝版本：'+AndroidApp.getVersionName();
 const latestEl=document.getElementById('appLatestVersion');if(latestEl)latestEl.textContent=latest?'最新版本：'+latest.version_name:'尚無已發布版本';
}
function bindDownloadGuard(){
 const list=document.getElementById('appReleaseList');if(!list||list.dataset.downloadGuardBound==='true')return;
 list.dataset.downloadGuardBound='true';
 list.addEventListener('click',async event=>{
  const button=event.target.closest('[data-app-release-download]');if(!button)return;
  let url;
  try{
   url=new URL(button.dataset.appReleaseDownload,window.location.href);
   if(url.protocol!=='https:')throw new Error('下載網址不安全，已停止操作。');
   button.disabled=true;
   await assertDownloadAvailable();
   window.location.assign(url.href);
  }catch(error){
   window.alert(error?.message||'目前無法確認維護狀態，已暫停下載。');
  }finally{button.disabled=false}
 });
}
async function init(){const list=document.getElementById('appReleaseList');if(!list)return;bindDownloadGuard();try{render(await loadReleases())}catch(e){list.innerHTML='<div class="empty">'+esc(e.message)+'</div>'}}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',init);else init();
window.AppReleaseCenter={loadReleases,assertDownloadAvailable};
})();