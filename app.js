(function(){const K='announcement_zone_theme';function mode(){return localStorage.getItem(K)||'system'}function apply(){const m=mode(),d=m==='dark'||(m==='system'&&matchMedia('(prefers-color-scheme: dark)').matches);document.documentElement.dataset.theme=d?'dark':'light'}apply();if(window.matchMedia)matchMedia('(prefers-color-scheme: dark)').addEventListener?.('change',()=>{if(mode()==='system')apply()});})();
const esc=s=>String(s??'').replace(/[&<>"']/g,m=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#039;'}[m]));
const $=id=>document.getElementById(id);
function configured(){return typeof SUPABASE_URL!=='undefined'&&typeof SUPABASE_ANON_KEY!=='undefined'&&SUPABASE_URL&&SUPABASE_ANON_KEY&&!String(SUPABASE_URL).includes('你的')&&!String(SUPABASE_URL).includes('請填入')&&!String(SUPABASE_ANON_KEY).includes('你的');}
function auth(){const t=localStorage.getItem('visitor_access_token');const h={apikey:SUPABASE_ANON_KEY,'Content-Type':'application/json'};if(t)h.Authorization='Bearer '+t;return h;}
function visitorToken(){return localStorage.getItem('visitor_access_token');}
function clearVisitorSession(){
  localStorage.removeItem('visitor_access_token');
  localStorage.removeItem('visitor_refresh_token');
}
async function getVisitorAccountActive(userId){
  if(!userId||!configured())return null;
  try{
    const url=SUPABASE_URL+'/rest/v1/visitor_accounts?select=active,is_active&id=eq.'+encodeURIComponent(userId)+'&limit=1';
    const r=await fetch(url,{headers:auth()});
    if(!r.ok)return null;
    const rows=await r.json();
    // An empty result can mean RLS hid the row (or it is missing); it does not prove the account is disabled.
    if(!Array.isArray(rows)||rows.length!==1)return null;
    return rows[0].active===true&&rows[0].is_active===true;
  }catch(e){return null}
}
async function refreshVisitorSession(){
  const rt=localStorage.getItem('visitor_refresh_token');
  if(!rt||!configured())return false;
  try{
    const r=await fetch(SUPABASE_URL+'/auth/v1/token?grant_type=refresh_token',{method:'POST',headers:{'Content-Type':'application/json','apikey':SUPABASE_ANON_KEY},body:JSON.stringify({refresh_token:rt})});
    const d=await r.json().catch(()=>({}));
    if(!r.ok||!d.access_token)return false;
    localStorage.setItem('visitor_access_token',d.access_token);
    if(d.refresh_token)localStorage.setItem('visitor_refresh_token',d.refresh_token);
    return true;
  }catch(e){return false}
}
async function ensureVisitorSession(){
  if(!visitorToken())return false;
  let user=await getCurrentUser();
  if(!user){
    const refreshed=await refreshVisitorSession();
    if(!refreshed){clearVisitorSession();return false;}
    user=await getCurrentUser();
  }
  if(!user?.id){clearVisitorSession();return false;}
  const active=await getVisitorAccountActive(user.id);
  if(active!==true){
    clearVisitorSession();
    show('visitorLoginError',active===false?'此訪客帳號目前已停用，請聯絡管理員。':'目前無法確認訪客帳號狀態，請稍後重新登入。');
    return false;
  }
  return true;
}
async function visitorLogin(){
  if(!configured()){show('visitorLoginError','尚未設定 Supabase。');return}
  const email=$('visitorEmail').value.trim(),password=$('visitorPassword').value;
  if(!email||!password){show('visitorLoginError','請輸入 Email 與密碼。');return}
  show('visitorLoginError','登入中…');
  $('visitorLoginButton')?.setAttribute('disabled','disabled');
  try{
    const r=await fetch(SUPABASE_URL+'/auth/v1/token?grant_type=password',{
      method:'POST',headers:{'Content-Type':'application/json','apikey':SUPABASE_ANON_KEY},
      body:JSON.stringify({email,password})
    });
    const d=await r.json().catch(()=>({}));
    if(!r.ok||!d.access_token){show('visitorLoginError',d.error_description||d.msg||'登入失敗，請確認帳號密碼。');return}
    localStorage.setItem('visitor_access_token',d.access_token);
    if(d.refresh_token)localStorage.setItem('visitor_refresh_token',d.refresh_token);
    const user=await getCurrentUser();
    if(!user?.id){clearVisitorSession();show('visitorLoginError','登入成功，但目前無法確認訪客帳號狀態，請稍後再試。');return}
    const active=await getVisitorAccountActive(user.id);
    if(active!==true){clearVisitorSession();show('visitorLoginError',active===false?'此訪客帳號目前已停用，請聯絡管理員。':'目前無法確認訪客帳號狀態，請稍後再試。');return}
    requestNativePushToken();
    $('visitorGate')?.classList.add('hidden');
    $('visitorLogout')?.classList.remove('hidden');
    await loadSite();
    await loadMyTickets();
  }catch(e){console.error(e);clearVisitorSession();show('visitorLoginError','無法連線或確認訪客帳號狀態，請稍後再試。')}
  finally{$('visitorLoginButton')?.removeAttribute('disabled')}
}
function setPushRegistrationStatus(message, state) {
  const el = $('myPushRegistrationStatus');
  if (el) { el.textContent = message; el.dataset.state = state || 'info'; }
  try { localStorage.setItem('push_registration_status', JSON.stringify({message, state: state || 'info', at: Date.now()})); } catch (_) {}
}
window.onNativePushToken = async function(token) {
  if (!token) { setPushRegistrationStatus('尚未取得推播識別碼，請稍後重試。', 'error'); return; }
  if (!visitorToken() || !configured()) { setPushRegistrationStatus('已取得識別碼，但目前登入狀態或伺服器設定不足，尚未完成註冊。', 'error'); return; }
  setPushRegistrationStatus('已取得識別碼，正在登記裝置…', 'pending');
  try {
    const r = await fetch(SUPABASE_URL + '/rest/v1/device_push_tokens?on_conflict=token', {
      method: 'POST',
      headers: { ...auth(), Prefer: 'resolution=merge-duplicates,return=minimal' },
      body: JSON.stringify({ token, platform: 'android', updated_at: new Date().toISOString() })
    });
    if (r.ok) setPushRegistrationStatus('✅ 推播裝置註冊成功。', 'success');
    else { const detail = await r.text(); console.warn('推播裝置註冊失敗', detail); setPushRegistrationStatus('❌ Supabase 註冊失敗（HTTP ' + r.status + '），請稍後重試。', 'error'); }
  } catch (e) { console.warn('推播裝置註冊失敗', e); setPushRegistrationStatus('❌ 無法連線至 Supabase，推播裝置尚未註冊。', 'error'); }
};
window.onNativePushTokenError = function(message) {
  setPushRegistrationStatus(message || '❌ 無法取得推播識別碼，請稍後重試。', 'error');
};
function requestNativePushToken() {
  setPushRegistrationStatus('正在向 Android 取得推播識別碼…', 'pending');
  try {
    if (window.AndroidApp && typeof AndroidApp.requestPushToken === 'function') AndroidApp.requestPushToken();
    else setPushRegistrationStatus('目前不是 Android App 環境，無法取得推播識別碼。', 'error');
  } catch (e) { console.warn(e); setPushRegistrationStatus('❌ 無法啟動推播註冊流程。', 'error'); }
}
function visitorLogout(){clearVisitorSession();location.href='index.html';}
function bindMobileNav(){
  document.querySelectorAll('.mobileNavToggle').forEach(btn=>{
    btn.addEventListener('click',()=>{
      const nav=btn.nextElementSibling; if(!nav)return;
      const open=nav.classList.toggle('mobileOpen');
      btn.setAttribute('aria-expanded',open?'true':'false');
      btn.textContent=open?'✕ 關閉選單':'☰ 選單';
    });
  });
  document.querySelectorAll('nav a').forEach(a=>a.addEventListener('click',()=>{
    const nav=a.closest('nav'); const btn=nav?.previousElementSibling;
    if(nav?.classList.contains('mobileOpen')){nav.classList.remove('mobileOpen');btn?.setAttribute('aria-expanded','false');if(btn)btn.textContent='☰ 選單';}
  }));
}
function show(id,msg){const e=$(id);if(e)e.textContent=msg;}
let __popupAnnouncements=[];
function popupStorageKey(id){return 'announcement_popup_read_'+id}
async function loadPopupAnnouncement(){
  if(!configured())return;
  try{
    const now=new Date().toISOString();
    const h=auth();
    const url=SUPABASE_URL+'/rest/v1/announcements?select=id,title,content,link_url,link_label,popup_mode,popup_start_at,popup_end_at,published_at&published=eq.true&popup_enabled=eq.true&popup_start_at=lte.'+encodeURIComponent(now)+'&or=(popup_end_at.is.null,popup_end_at.gte.'+encodeURIComponent(now)+')&order=pinned.desc,published_at.desc,created_at.desc&limit=5';
    const r=await fetch(url,{headers:h});
    if(!r.ok)return;
    const rows=await r.json();
    if(!rows.length)return;
    const uid=(await getCurrentUser())?.id||null;
    let readIds=new Set();
    if(uid){
      const rr=await fetch(SUPABASE_URL+'/rest/v1/announcement_reads?user_id=eq.'+encodeURIComponent(uid)+'&announcement_id=in.('+rows.map(x=>encodeURIComponent(x.id)).join(',')+')&select=announcement_id',{headers:auth()});
      if(rr.ok)(await rr.json()).forEach(x=>readIds.add(x.announcement_id));
    }
    const candidate=rows.find(x=>{
      if(x.popup_mode==='once') return !readIds.has(x.id) && localStorage.getItem(popupStorageKey(x.id))!=='1';
      return sessionStorage.getItem(popupStorageKey(x.id))!=='1';
    });
    if(candidate)showPopupAnnouncement(candidate);
  }catch(e){console.warn('彈窗公告載入失敗:',e)}
}
function showPopupAnnouncement(x){
  document.getElementById('announcementPopup')?.remove();
  const wrap=document.createElement('div');wrap.id='announcementPopup';wrap.className='announcementPopup';
  wrap.innerHTML='<div class="announcementPopupBackdrop" data-popup-close></div><div class="announcementPopupDialog" role="dialog" aria-modal="true" aria-labelledby="announcementPopupTitle"><div class="announcementPopupIcon">📢</div><div class="announcementPopupDate">重要公告</div><h2 id="announcementPopupTitle">'+esc(x.title)+'</h2><div class="announcementPopupContent">'+esc(x.content).replace(/\n/g,'<br>')+'</div>'+(x.link_url?'<p><a class="btn secondary" href="'+esc(x.link_url)+'" target="_blank" rel="noopener noreferrer">🔗 '+esc(x.link_label||'查看詳情')+'</a></p>':'')+'<button class="btn announcementPopupConfirm" type="button" id="announcementPopupConfirm">✓ 我已閱讀</button></div>';
  document.body.appendChild(wrap);
  document.body.classList.add('popupOpen');
  const close=async()=>{
    if(x.popup_mode==='once'){
      localStorage.setItem(popupStorageKey(x.id),'1');
      const uid=(await getCurrentUser())?.id;
      if(uid){
        await fetch(SUPABASE_URL+'/rest/v1/announcement_reads',{method:'POST',headers:{...auth(),Prefer:'resolution=ignore-duplicates'},body:JSON.stringify({announcement_id:x.id,user_id:uid})}).catch(()=>{});
      }
    }else sessionStorage.setItem(popupStorageKey(x.id),'1');
    wrap.remove();document.body.classList.remove('popupOpen');
  };
  $('announcementPopupConfirm')?.addEventListener('click',close);
  document.addEventListener('keydown',function escPopup(e){if(e.key==='Escape'){close();document.removeEventListener('keydown',escPopup)}});
}
async function loadSite(){if(!configured())return;try{const h=auth();const s=await fetch(SUPABASE_URL+'/rest/v1/site_settings?select=*&id=eq.1',{headers:h});if(s.ok){const a=await s.json();if(a[0])apply(a[0])}const n=await fetch(SUPABASE_URL+'/rest/v1/announcements?select=*&published=eq.true&published_at=lte.'+encodeURIComponent(new Date().toISOString())+'&order=pinned.desc,published_at.desc,created_at.desc&limit=3',{headers:h});if(n.ok){const rows=await n.json();$('newsList')&&($('newsList').innerHTML=rows.length?rows.map(card).join(''):'<div class="empty">目前還沒有公告。</div>')}await loadPopupAnnouncement()}catch(e){console.error(e);$('newsList')&&($('newsList').innerHTML='<div class="empty">目前無法載入公告。</div>')}}
function card(x){
  const link=x.link_url?'<p><a class="btn secondary" href="'+esc(x.link_url)+'" target="_blank" rel="noopener noreferrer">🔗 '+esc(x.link_label||'查看連結')+'</a></p>':'';
  const content=String(x.content||'');
  const canExpand=content.length>140 || content.split('\n').length>4;
  const more=canExpand?'<button type="button" class="noticeMore" onclick="toggleNotice(this)" aria-expanded="false">查看更多</button>':'';
  return '<article class="notice" id="announcement-'+esc(x.id||'')+'" data-announcement-id="'+esc(x.id||'')+'"><div class="date">'+(x.pinned?'📌 ':'')+esc(x.date||String(x.published_at||'').slice(0,10))+' · '+esc(x.category||'最新消息')+'</div><h3>'+esc(x.title)+'</h3><p class="noticeContent'+(canExpand?' isCollapsed':'')+'">'+esc(content).replace(/\n/g,'<br>')+'</p>'+more+link+'</article>';
}
function toggleNotice(button){
  const content=button.previousElementSibling;
  if(!content||!content.classList.contains('noticeContent'))return;
  const expanded=content.classList.toggle('isExpanded');
  content.classList.toggle('isCollapsed',!expanded);
  button.textContent=expanded?'收起':'查看更多';
  button.setAttribute('aria-expanded',String(expanded));
}
function apply(s){const ids=['siteName','heroTitle','heroText','aboutTitle','aboutSubtitle','about1Title','about1Text','about2Title','about2Text','featuresTitle','featuresSubtitle','f1Title','f1Text','f2Title','f2Text','f3Title','f3Text','f4Title','f4Text','contact1','contact2','contact3'];const keys=['site_name','hero_title','hero_text','about_title','about_subtitle','about1_title','about1_text','about2_title','about2_text','features_title','features_subtitle','f1_title','f1_text','f2_title','f2_text','f3_title','f3_text','f4_title','f4_text','contact1','contact2','contact3'];ids.forEach((id,i)=>{const e=$(id);if(e&&s[keys[i]]!=null)e.textContent=s[keys[i]]});if(s.hero_image&&$('heroImage'))$('heroImage').src=s.hero_image;if(s.site_name){document.title=s.site_name;if($('footerName'))$('footerName').textContent=s.site_name;if($('footerText'))$('footerText').textContent='© 2026 '+s.site_name+'｜私人網站'}}
async function loadAllNews(category='all'){if(!configured())return;const h=auth();let url=SUPABASE_URL+'/rest/v1/announcements?select=*&published=eq.true&published_at=lte.'+encodeURIComponent(new Date().toISOString())+'&order=pinned.desc,published_at.desc,created_at.desc';if(category!=='all')url+='&category=eq.'+encodeURIComponent(category);const r=await fetch(url,{headers:h});const rows=r.ok?await r.json():[];if($('allNews'))$('allNews').innerHTML=rows.length?rows.map(card).join(''):'<div class="empty">目前沒有符合條件的公告。</div>';const target=location.hash.match(/^#announcement-(.+)$/);if(target){const item=document.querySelector('[data-announcement-id="'+CSS.escape(decodeURIComponent(target[1]))+'"]');if(item)setTimeout(()=>item.scrollIntoView({behavior:'smooth',block:'center'}),150)}document.querySelectorAll('.filter').forEach(b=>b.onclick=()=>{document.querySelectorAll('.filter').forEach(x=>x.classList.remove('active'));b.classList.add('active');loadAllNews(b.dataset.category)})}
async function loadProducts(){if(!configured())return;const grid=$('productGrid');if(!grid)return;grid.innerHTML='<div class="loading">正在載入商品…</div>';try{const r=await fetch(SUPABASE_URL+'/rest/v1/products?select=*&active=eq.true&order=created_at.desc',{headers:auth()});if(!r.ok){const detail=await r.text().catch(()=> '');console.error('商品讀取失敗',r.status,detail);grid.innerHTML='<div class="empty">商品載入失敗（HTTP '+r.status+'），請稍後重新整理。</div>';return;}const rows=await r.json();grid.innerHTML=rows.length?rows.map(productCard).join(''):'<div class="empty">目前沒有上架商品。</div>';}catch(e){console.error('商品讀取失敗',e);grid.innerHTML='<div class="empty">目前無法連線載入商品，請稍後再試。</div>';}}
function productCard(p){return '<article class="productCard">'+(p.image_url?'<img src="'+esc(p.image_url)+'" alt="'+esc(p.name)+'">':'<div class="productImage">📦</div>')+'<div class="productBody"><div class="date">'+esc(p.category||'商品')+'</div><h3>'+esc(p.name)+'</h3><p>'+esc(p.description||'')+'</p><strong>NT$ '+Number(p.price||0).toLocaleString()+'</strong><div class="productBuyRow"><a class="btn" href="checkout.html?product_id='+encodeURIComponent(p.id)+'">🛒 立即購買</a></div></div></article>'}
async function sendTicket(){if(!visitorToken()){show('ticketMsg','請先登入訪客帳號。');return}const subject=$('ticketSubject').value.trim(),message=$('ticketMessage').value.trim();if(!subject||!message){show('ticketMsg','請填寫主旨與內容。');return}const r=await fetch(SUPABASE_URL+'/rest/v1/support_tickets',{method:'POST',headers:auth(),body:JSON.stringify({subject,message})});show('ticketMsg',r.ok?'✅ 已送出，管理員會處理。':'❌ 送出失敗，請稍後再試。');if(r.ok){$('ticketSubject').value='';$('ticketMessage').value='';await loadMyTickets()}}
function supportStatusText(s){return s==='closed'?'⚪ 已結案':s==='answered'?'🟢 已回覆':'🟠 處理中'}
async function loadMyTickets(){
  if(!$('myTickets')||!visitorToken())return;
  const r=await fetch(SUPABASE_URL+'/rest/v1/support_tickets?select=*&order=created_at.desc',{headers:auth()});
  const rows=r.ok?await r.json():[];
  $('myTickets').innerHTML=rows.length?rows.map(t=>{
    const reply=t.admin_reply?'<hr><p><b>管理員回覆：</b>'+esc(t.admin_reply).replace(/\n/g,'<br>')+'</p>':'<p class="sub">等待管理員回覆。</p>';
    const action=t.status!=='closed'?'<div class="supportActions"><button class="btn secondary" type="button" data-close-ticket="'+esc(t.id)+'">✓ 我已解決</button></div>':'';
    return '<article class="notice supportTicketCard"><div class="date">'+supportStatusText(t.status)+' · '+esc(String(t.updated_at||t.created_at).slice(0,16).replace('T',' '))+'</div><h3>'+esc(t.subject)+'</h3><p>'+esc(t.message).replace(/\n/g,'<br>')+'</p>'+reply+action+'</article>';
  }).join(''):'<div class="empty">尚無客服紀錄。</div>';
  document.querySelectorAll('[data-close-ticket]').forEach(b=>b.addEventListener('click',()=>closeMyTicket(b.dataset.closeTicket)));
}
async function closeMyTicket(id){if(!visitorToken()||!confirm('確定要將此客服案件結案嗎？'))return;const r=await fetch(SUPABASE_URL+'/rest/v1/rpc/close_my_support_ticket',{method:'POST',headers:{...auth(),Prefer:'return=representation'},body:JSON.stringify({p_ticket_id:id})});let ok=false;if(r.ok){const d=await r.json().catch(()=>false);ok=d===true||(Array.isArray(d)&&d[0]===true)}if(ok){await loadMyTickets();await loadMyOverview()}else alert('結案失敗，請稍後再試。')}

function couponStatus(c){
  if(c.used) return {text:'⚫ 已使用',cls:'used'};
  if(c.expires_at && new Date(c.expires_at)<new Date()) return {text:'⚪ 已過期',cls:'expired'};
  const soon=c.expires_at && (new Date(c.expires_at)-new Date()<7*86400000);
  return {text:soon?'🟡 即將到期':'🟢 可使用',cls:soon?'soon':'available'};
}
function couponCard(c){
  const s=couponStatus(c);
  const canUse=!c.used&&(!c.expires_at||new Date(c.expires_at)>=new Date());
  return '<article class="couponCard '+s.cls+'"><div class="couponTop"><span>'+esc(s.text)+'</span><span>🎟️</span></div><h3>'+esc(c.title)+'</h3><p>'+esc(c.description||'')+'</p>'+(c.discount?'<strong class="couponDiscount">'+esc(c.discount)+'</strong>':'')+'<div class="couponCode">'+esc(c.code)+'</div><div class="date">'+(c.expires_at?'有效至：'+esc(String(c.expires_at).slice(0,10)):'無期限')+'</div>'+(canUse?'<button class="couponUseBtn" data-coupon-use="'+esc(c.id)+'">🎟️ 使用優惠券</button>':'')+'</article>';
}

async function useMyCoupon(id){
  if(!id||!visitorToken())return;
  if(!confirm('確定要使用這張優惠券嗎？\n使用後將無法再次使用。'))return;
  try{
    const r=await fetch(SUPABASE_URL+'/rest/v1/rpc/use_growth_coupon',{method:'POST',headers:{...auth(),'Content-Type':'application/json'},body:JSON.stringify({p_coupon_id:id})});
    const data=await r.json().catch(()=>({}));
    if(!r.ok||data.success===false){
      alert('❌ 使用失敗：'+(data.error||data.message||'請稍後再試'));
      return;
    }
    alert('✅ 優惠券已使用！');
    await loadMyCoupons();
    if($('overviewCouponCount'))loadMyOverview();
  }catch(e){
    console.error('使用優惠券例外:',e);
    alert('❌ 使用失敗：請檢查網路連線後再試');
  }
}
async function loadMyCoupons(){
  const box=$('myCoupons'), gate=$('couponGate');
  if(!box) return;
  if(!visitorToken()){
    box.classList.add('hidden'); gate?.classList.remove('hidden'); return;
  }
  gate?.classList.add('hidden'); box.classList.remove('hidden');
  box.innerHTML='<div class="loading">正在載入優惠券…</div>';
  try{
    const r=await fetch(SUPABASE_URL+'/rest/v1/coupons?select=*&order=created_at.desc',{headers:auth()});
    const rows=r.ok?await r.json():[];
    if(!r.ok){
      console.error('優惠券載入失敗:',r.status,rows);
      box.innerHTML='<div class="empty">優惠券載入失敗，請重新整理後再試。</div>';
      return;
    }
    box.innerHTML=rows.length?rows.map(couponCard).join(''):'<div class="empty">目前沒有優惠券。</div>';
    box.querySelectorAll('[data-coupon-use]').forEach(btn=>btn.addEventListener('click',()=>useMyCoupon(btn.dataset.couponUse)));
  }catch(e){
    console.error('優惠券載入例外:',e);
    box.innerHTML='<div class="empty">優惠券載入失敗，請重新整理後再試。</div>';
  }
}

async function loadCompetitionMenu(){
  const menus=[...document.querySelectorAll('#competitionMenu')];
  if(!menus.length||!configured())return;
  const cacheKey='competition-menu-v4';
  const now=Date.now();
  try{
    const cached=sessionStorage.getItem(cacheKey);
    if(cached){
      const data=JSON.parse(cached);
      if(data?.at && now-data.at<5*60*1000 && Array.isArray(data.groups)){
        renderCompetitionMenus(menus,data.groups); return;
      }
    }
  }catch(e){}
  const h=auth();
  try{
    const [cr,gr]=await Promise.all([
      fetch(SUPABASE_URL+'/rest/v1/competitions?select=id,name,category&published=eq.true&order=event_date.desc,created_at.desc&limit=200',{headers:h}),
      fetch(SUPABASE_URL+'/rest/v1/competition_categories?select=name,parent_category&order=name.asc&limit=100',{headers:h})
    ]);
    const rows=cr.ok?await cr.json():[];
    const cats=gr.ok?await gr.json():[];
    const groups={minecraft:[],egg:[],custom:[]};
    cats.forEach(c=>{
      if(!c?.name||c.name==='Minecraft'||c.name==='蛋仔')return;
      if(c.parent_category==='蛋仔') groups.egg.push(c.name);
      else groups.custom.push(c.name);
    });
    // 若舊資料尚未完成 migration，名稱含「蛋仔」的既有分類仍歸入蛋仔子選單。
    rows.forEach(x=>{
      const cat=x?.category;
      if(!cat||cat==='Minecraft'||cat==='蛋仔')return;
      if(!cats.some(c=>c.name===cat) && cat.includes('蛋仔') && !groups.egg.includes(cat)) groups.egg.push(cat);
      else if(!cats.some(c=>c.name===cat) && !groups.custom.includes(cat)) groups.custom.push(cat);
    });
    groups.egg.sort((a,b)=>a.localeCompare(b,'zh-Hant'));
    groups.custom.sort((a,b)=>a.localeCompare(b,'zh-Hant'));
    const data={at:now,groups};
    try{sessionStorage.setItem(cacheKey,JSON.stringify(data));}catch(e){}
    renderCompetitionMenus(menus,groups);
  }catch(e){
    console.error('歷屆成績選單載入失敗:',e);
    renderCompetitionMenus(menus,{minecraft:[],egg:[],custom:[]});
  }
}
function renderCompetitionMenus(menus,groups){
  const link=(cat,icon)=>'<a href="competitions.html?category='+encodeURIComponent(cat)+'">'+icon+' '+esc(cat)+' 分類</a>';
  const eggChildren=(groups.egg||[]).map(cat=>'<a class="dropdownSubLink" href="competitions.html?category='+encodeURIComponent(cat)+'">'+esc(cat)+'</a>').join('');
  const custom=(groups.custom||[]).map(cat=>link(cat,'🏷️')).join('');
  const egg=
    '<div class="dropdownNested">'+
      '<a class="dropdownNestedTitle" href="competitions.html?category='+encodeURIComponent('蛋仔')+'">🥚 蛋仔派對 <span>▸</span></a>'+
      (eggChildren?'<div class="dropdownSubmenu">'+eggChildren+'</div>':'')+
    '</div>';
  const html='<a href="competitions.html">📚 全部歷屆成績</a><a href="competitions.html#leaderboard">🏆 達人榜</a>'+link('Minecraft','🎮')+egg+custom;
  menus.forEach(m=>m.innerHTML=html);
}

async function loadQuickLinks(){
  const panel=$('quickLinksPanel');
  const list=$('quickLinksList');
  if(!panel||!list||!configured()){if(panel)panel.classList.add('hidden');return}
  const h=auth();
  try{
    const r=await fetch(SUPABASE_URL+'/rest/v1/quick_links?select=id,name,url,icon,sort_order&visible=eq.true&order=sort_order.asc,created_at.asc',{headers:h});
    if(!r.ok){panel.classList.add('hidden');return}
    const rows=await r.json();
    if(!rows.length){panel.classList.add('hidden');return}
    list.innerHTML=rows.map(x=>{
      const icon=x.icon?'<span class="quickLinkIcon">'+esc(x.icon)+'</span>':'<span class="quickLinkIcon">🔗</span>';
      const target=/^https?:\/\//i.test(x.url)?' target="_blank" rel="noopener noreferrer"':'';
      return '<a class="quickLinkItem" href="'+esc(x.url)+'"'+target+'>'+icon+'<span>'+esc(x.name)+'</span></a>';
    }).join('');
    panel.classList.remove('hidden');
  }catch(e){
    console.error('快速連結載入失敗:',e);
    panel.classList.add('hidden');
  }
}


async function getCurrentUser(){
  const token=visitorToken();
  if(!token)return null;
  try{
    const r=await fetch(SUPABASE_URL+'/auth/v1/user',{headers:{apikey:SUPABASE_ANON_KEY,Authorization:'Bearer '+token}});
    if(!r.ok)return null;
    return await r.json();
  }catch(e){return null}
}
function competitionStatus(date){
  if(!date)return {key:'unknown',label:'日期未設定',icon:'📅'};
  const d=new Date(date+'T00:00:00');
  const now=new Date();
  const today=new Date(now.getFullYear(),now.getMonth(),now.getDate());
  const event=new Date(d.getFullYear(),d.getMonth(),d.getDate());
  if(event.getTime()>today.getTime())return {key:'upcoming',label:'即將開始',icon:'🟢'};
  if(event.getTime()===today.getTime())return {key:'today',label:'今天舉行',icon:'🟡'};
  return {key:'ended',label:'已結束',icon:'⚪'};
}
function competitionStatusBadge(date){const s=competitionStatus(date);return '<span class="competitionStatus status-'+s.key+'">'+s.icon+' '+s.label+'</span>';}
function competitionResultCard(r){
  const medal=r.place===1?'🥇':r.place===2?'🥈':r.place===3?'🥉':'';
  return '<article class="notice competitionResult"><div class="date">'+medal+' 第 '+esc(r.place)+' 名</div><h3>'+esc(r.player_name)+'</h3>'+(r.score!==null&&r.score!==undefined&&r.score!==''?'<p><b>分數：</b>'+esc(r.score)+'</p>':'')+(r.prize?'<p><b>獎項：</b>'+esc(r.prize)+'</p>':'')+'</article>';
}
const LEADERBOARD_POINTS={1:5,2:3,3:2};

function leaderboardPoints(place){
  const n=Number(place);
  return LEADERBOARD_POINTS[n]??1;
}
function leaderboardMedal(rank){
  return rank===1?'🥇':rank===2?'🥈':rank===3?'🥉':'🏅';
}
function leaderboardRankClass(rank){
  return rank<=3?' topRank':'';
}
function renderLeaderboardRow(x){
  const medal=leaderboardMedal(x.rank);
  const displayName=x.player_name||'未命名會員';
  return '<article class="leaderboardRow'+leaderboardRankClass(x.rank)+'">'+
    '<div class="leaderboardRank">'+medal+' <b>#'+x.rank+'</b></div>'+
    '<div class="leaderboardPlayer"><h3>'+esc(displayName)+'</h3><div class="leaderboardMeta">'+
      '積分 <b>'+x.points+'</b>　·　參賽 '+x.events+' 場　·　🥇 '+x.first+'　🥈 '+x.second+'　🥉 '+x.third+
    '</div></div>'+
  '</article>';
}
async function loadLeaderboard(category){
  const box=$('leaderboardList'), summary=$('leaderboardSummary');
  if(!box||!configured())return;
  box.innerHTML='<div class="loading">正在整理達人榜…</div>';
  if(summary)summary.innerHTML='';
  const h=auth();
  try{
    const cr=await fetch(SUPABASE_URL+'/rest/v1/competitions?select=id,name,category,event_date&published=eq.true&order=event_date.desc,created_at.desc&limit=2000',{headers:h});
    if(!cr.ok){throw new Error('competitions '+cr.status)}
    const comps=await cr.json();
    const compMap=new Map(comps.map(c=>[String(c.id),c]));
    const ids=comps.map(c=>String(c.id));
    if(category) comps.splice(0,comps.length,...comps.filter(c=>c.category===category));
    const allowed=new Set(comps.map(c=>String(c.id)));
    if(!ids.length || !allowed.size){
      if(summary)summary.innerHTML='<div class="leaderboardStat"><b>0</b><span>上榜玩家</span></div><div class="leaderboardStat"><b>'+comps.length+'</b><span>計入比賽</span></div>';
      box.innerHTML='<div class="empty">目前還沒有公開比賽成績建立達人榜。</div>';
      return;
    }
    const rr=await fetch(SUPABASE_URL+'/rest/v1/competition_results?select=competition_id,user_id,player_name,place,score,prize&competition_id=in.('+[...allowed].map(encodeURIComponent).join(',')+')&limit=5000',{headers:h});
    if(!rr.ok){throw new Error('competition_results '+rr.status)}
    const results=await rr.json();
    const map=new Map();
    results.forEach(r=>{
      const cid=String(r.competition_id||'');
      if(!allowed.has(cid))return;
      const key=r.user_id?('u:'+r.user_id):('n:'+String(r.player_name||'').trim().toLowerCase());
      if(!key || key==='n:')return;
      if(!map.has(key))map.set(key,{player_name:r.player_name||'未命名會員',points:0,events:0,first:0,second:0,third:0});
      const x=map.get(key), place=Number(r.place);
      x.points+=leaderboardPoints(place);
      x.events+=1;
      if(place===1)x.first++;
      else if(place===2)x.second++;
      else if(place===3)x.third++;
      if(r.player_name)x.player_name=r.player_name;
    });
    const rows=[...map.values()].sort((a,b)=>
      b.points-a.points||b.first-a.first||b.second-a.second||b.third-a.third||b.events-a.events||String(a.player_name).localeCompare(String(b.player_name),'zh-Hant')
    );
    let last=null;
    rows.forEach((x,i)=>{
      const same=last&&x.points===last.points&&x.first===last.first&&x.second===last.second&&x.third===last.third&&x.events===last.events;
      x.rank=same?last.rank:i+1; last=x;
    });
    if(summary)summary.innerHTML='<div class="leaderboardStat"><b>'+rows.length+'</b><span>上榜玩家</span></div><div class="leaderboardStat"><b>'+comps.length+'</b><span>計入比賽</span></div>';
    box.innerHTML=rows.length?rows.slice(0,50).map(renderLeaderboardRow).join(''):'<div class="empty">目前還沒有足夠的公開成績建立達人榜。</div>';
    if(rows.length>50)box.innerHTML+='<div class="empty leaderboardMore">目前顯示前 50 名。</div>';
  }catch(e){
    console.error('達人榜載入失敗:',e);
    box.innerHTML='<div class="empty">目前無法載入達人榜，請稍後再試。</div>';
  }
}


async function getMyRegistration(competitionId){
  if(!visitorToken())return null;
  const uid=(await getCurrentUser())?.id;if(!uid)return null;
  const r=await fetch(SUPABASE_URL+'/rest/v1/competition_registrations?select=*&competition_id=eq.'+encodeURIComponent(competitionId)+'&user_id=eq.'+encodeURIComponent(uid)+'&limit=1',{headers:auth()});
  if(!r.ok)return null; const a=await r.json(); return a[0]||null;
}
async function loadRegistrationProfile(){
  const u=await getCurrentUser(); if(!u)return null;
  const r=await fetch(SUPABASE_URL+'/rest/v1/profiles?id=eq.'+encodeURIComponent(u.id)+'&select=id,nickname,member_no',{headers:auth()});
  const p=(r.ok?(await r.json()):[])[0]||{};
  return {id:u.id,email:u.email||'',nickname:p.nickname||'',member_no:p.member_no};
}
async function checkinCompetition(competitionId, box){
  const code=box?.querySelector('[data-checkin-code]')?.value.trim(); const msgEl=box?.querySelector('[data-checkin-msg]'); const btn=box?.querySelector('[data-checkin-submit]');
  if(!code){if(msgEl)msgEl.textContent='請輸入活動提供的簽到碼。';return}
  if(btn){btn.disabled=true;btn.textContent='簽到處理中…'}
  try{
    const r=await fetch(SUPABASE_URL+'/rest/v1/rpc/checkin_competition',{method:'POST',headers:{...auth(),Prefer:'return=representation'},body:JSON.stringify({p_competition_id:competitionId,p_code:code})});
    const d=await r.json().catch(()=>null);
    if(!r.ok)throw new Error(d?.message||d?.hint||d?.details||('HTTP '+r.status));
    if(msgEl)msgEl.textContent=d?.already?'✅ 你已經簽到過了。':'✅ 簽到成功！'+(Number(d?.points_awarded||0)>0?' 獲得 '+d.points_awarded+' 成長積分。':'');
    if(!d?.already){try{const u=await getCurrentUser();if(u)await fetch(SUPABASE_URL+'/rest/v1/notifications',{method:'POST',headers:{...auth(),Prefer:'return=minimal'},body:JSON.stringify([{user_id:u.id,type:'活動',title:'📍 活動簽到成功',content:'你已完成活動簽到。'+(Number(d?.points_awarded||0)>0?' 獲得 '+d.points_awarded+' 成長積分。':'')}])})}catch(e){console.error('簽到通知建立失敗',e)}}
    if(typeof loadMyGrowth==='function')setTimeout(()=>loadMyGrowth(),300);
    if(typeof loadMyCompetitions==='function')setTimeout(()=>loadMyCompetitions(),300);
  }catch(e){if(msgEl)msgEl.textContent='❌ '+(e.message||'簽到失敗，請稍後再試。');console.error('checkinCompetition:',e)}
  finally{if(btn){btn.disabled=false;btn.textContent='📍 立即簽到'}}
}
function checkinBox(c){
  if(!c.checkin_enabled)return ''; const now=Date.now(); const start=c.checkin_start_at?new Date(c.checkin_start_at).getTime():0; const end=c.checkin_end_at?new Date(c.checkin_end_at).getTime():Infinity; const open=now>=start&&now<=end;
  return '<div class="registrationBox checkinBox" data-checkin-competition="'+esc(c.id)+'"><div class="registrationStatus">📍 活動簽到 · '+(open?'🟢 開放中':'⚪ 尚未開放／已結束')+(Number(c.checkin_points||0)>0?' · 簽到可得 '+esc(c.checkin_points)+' 💎':'')+'</div><div class="registrationForm"><label>簽到碼<input data-checkin-code maxlength="40" placeholder="輸入活動現場提供的簽到碼" '+(open?'':'disabled')+'></label></div><div class="competitionActions"><button class="btn" type="button" data-checkin-submit '+(open?'':'disabled')+'>📍 立即簽到</button></div><small data-checkin-msg></small></div>';
}
function bindCheckinBox(c,box){const b=box?.querySelector('[data-checkin-submit]');if(b)b.onclick=()=>checkinCompetition(c.id,box)}
function registrationStatusText(status){return {active:'已報名',pending:'待審核',approved:'已通過',rejected:'未通過',cancelled:'已取消'}[status]||'未報名'}
function registrationStatusIcon(status){return {active:'🟢',pending:'🟡',approved:'🟢',rejected:'🔴',cancelled:'⚪'}[status]||'📝'}
function registrationDeadlineText(c){if(!c.registration_deadline)return '';const d=new Date(c.registration_deadline);if(Number.isNaN(d.getTime()))return '';return ' · 報名截止：'+d.toLocaleString('zh-TW',{year:'numeric',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit'})}
function registrationForm(c,reg,profile){
  const status=reg?.status||'未報名'; const active=['active','pending','approved'].includes(status);
  const deadlinePassed=c.registration_deadline && Date.now()>new Date(c.registration_deadline).getTime();
  const fields=Array.isArray(c.registration_fields)?c.registration_fields:[];
  const custom=reg?.custom_fields||{};
  const fieldHtml=fields.map((name,i)=>'<label>'+esc(name)+'<input data-reg-field="'+esc(String(i))+'" data-field-name="'+esc(name)+'" value="'+esc(custom[name]||'')+'" maxlength="200" '+(active?'disabled':'')+'></label>').join('');
  let actions='';
  if(active) actions='<button class="btn secondary" data-reg-edit="'+esc(c.id)+'">✏️ 修改報名</button><button class="btn secondary" data-reg-cancel="'+esc(c.id)+'">❌ 取消報名</button>';
  else if(!deadlinePassed) actions='<button class="btn" data-reg-submit="'+esc(c.id)+'">📝 '+(status==='cancelled'?'重新報名':status==='rejected'?'重新申請':'我要報名')+'</button>';
  else actions='<span class="sub">⛔ 報名已截止</span>';
  return '<div class="registrationBox" data-registration-box="'+esc(c.id)+'"><div class="registrationStatus">'+registrationStatusIcon(status)+' 報名狀態：<b>'+esc(registrationStatusText(status))+'</b>'+registrationDeadlineText(c)+(c.registration_capacity?' · 名額上限：'+esc(c.registration_capacity):'')+'</div>'+
    (active?'<p class="sub">已完成報名。如需更改資料，可按「修改報名」。':'<p class="sub">登入會員可直接報名，會員基本資料會自動帶入。'+(c.registration_approval?' 此活動需要管理員審核。':'')+'</p>')+
    '<div class="registrationForm"><label>會員編號<input value="'+esc(profile?.member_no!=null?String(profile.member_no).padStart(3,'0'):'—')+'" readonly></label><label>暱稱<input data-reg-nickname value="'+esc(reg?.nickname||profile?.nickname||'')+'" maxlength="40" '+(active?'disabled':'')+'></label><label>Email<input value="'+esc(reg?.email||profile?.email||'')+'" readonly></label><label>備註／補充說明<textarea data-reg-note maxlength="1000" rows="3" '+(active?'disabled':'')+'>'+esc(reg?.note||'')+'</textarea></label>'+fieldHtml+'</div><div data-capacity-info class="sub"></div><div data-waitlist-box></div><div class="competitionActions">'+actions+'</div><small data-reg-msg></small></div>';
}
async function getMyWaitlist(competitionId){
  if(!visitorToken())return null; const uid=(await getCurrentUser())?.id;if(!uid)return null;
  const r=await fetch(SUPABASE_URL+'/rest/v1/competition_waitlist?select=*&competition_id=eq.'+encodeURIComponent(competitionId)+'&user_id=eq.'+encodeURIComponent(uid)+'&limit=1',{headers:auth()});
  if(!r.ok)return null; const a=await r.json(); return a[0]||null;
}
async function refreshRegistrationCapacity(c,box){
  const info=box.querySelector('[data-capacity-info]'), wait=box.querySelector('[data-waitlist-box]');
  if(!info||!wait)return;
  if(!c.registration_capacity){info.textContent='';wait.innerHTML='';return;}
  // RLS limits members to their own registrations; never derive global capacity from client-visible rows.
  info.textContent='名額由系統於送出報名時即時確認。';
  wait.innerHTML='';
  if(c.waitlist_enabled===false)return;
  const own=await getMyRegistration(c.id);
  const hasActiveRegistration=['active','approved','pending'].includes(own?.status||'');
  const wl=await getMyWaitlist(c.id);
  if(hasActiveRegistration&&wl?.status!=='waiting')return;
  if(wl?.status==='waiting'){
    wait.innerHTML='<div class="registrationStatus">'+(hasActiveRegistration?'✅ 你已有有效報名，同時仍在候補名單中，建議取消候補。':'🕐 你目前在候補第 '+esc(wl.position)+' 位')+'</div><div class="competitionActions"><button class="btn secondary" type="button" data-leave-waitlist>取消候補</button></div>';
    wait.querySelector('[data-leave-waitlist]')?.addEventListener('click',async()=>{
      const b=wait.querySelector('[data-leave-waitlist]');
      if(!confirm('確定要取消這場活動的候補嗎？'))return;
      b.disabled=true;b.textContent='取消中…';
      const rr=await fetch(SUPABASE_URL+'/rest/v1/rpc/leave_competition_waitlist',{method:'POST',headers:{...auth(),Prefer:'return=representation'},body:JSON.stringify({p_competition_id:c.id})});
      const d=await rr.json().catch(()=>({}));
      if(!rr.ok){box.querySelector('[data-reg-msg]').textContent='❌ '+(d.message||d.hint||'取消候補失敗');b.disabled=false;b.textContent='取消候補';return}
      box.querySelector('[data-reg-msg]').textContent=d.already?'ℹ️ 目前沒有等待中的候補紀錄。':'✅ 已取消候補。';
      await refreshRegistrationCapacity(c,box);
    });
    return;
  }
  if(hasActiveRegistration)return;
  if(wl?.status==='promoted'){
    wait.innerHTML='<div class="registrationStatus">🟢 你已由候補遞補，請重新整理查看報名狀態。</div>';
    return;
  }
  wait.innerHTML='<div class="competitionActions"><button class="btn secondary" type="button" data-join-waitlist>🕐 加入候補（系統會先確認名額）</button></div>';
  wait.querySelector('[data-join-waitlist]')?.addEventListener('click',async()=>{
    const b=wait.querySelector('[data-join-waitlist]');b.disabled=true;b.textContent='加入中…';
    const rr=await fetch(SUPABASE_URL+'/rest/v1/rpc/join_competition_waitlist',{method:'POST',headers:{...auth(),Prefer:'return=representation'},body:JSON.stringify({p_competition_id:c.id,p_note:null})});
    const d=await rr.json().catch(()=>({}));
    if(!rr.ok){const detail=d.message||d.hint||'';box.querySelector('[data-reg-msg]').textContent=detail.includes('目前仍有名額，可以直接報名')?'ℹ️ 目前尚有空缺名額，請直接報名；額滿時再加入候補。':'❌ '+(detail||'目前無法加入候補');b.disabled=false;b.textContent='🕐 加入候補（系統會先確認名額）';return}
    box.querySelector('[data-reg-msg]').textContent=d.already?'ℹ️ 你已在候補名單中。':'✅ 已加入候補，第 '+d.position+' 位。';
    await refreshRegistrationCapacity(c,box);
  });
}
async function prepareRegistrationBox(c,box){
  if(!box||!visitorToken())return;
  const profile=await loadRegistrationProfile(); const reg=await getMyRegistration(c.id);
  box.innerHTML=registrationForm(c,reg,profile); bindRegistrationBox(c,box); await refreshRegistrationCapacity(c,box);
}
function bindRegistrationBox(c,box){
  const submit=box.querySelector('[data-reg-submit]'); const edit=box.querySelector('[data-reg-edit]'); const cancel=box.querySelector('[data-reg-cancel]');
  if(submit)submit.onclick=()=>submitRegistration(c,box);
  if(edit)edit.onclick=()=>{box.querySelectorAll('input[data-reg-nickname],textarea[data-reg-note],input[data-reg-field]').forEach(x=>x.disabled=false);edit.remove();const b=document.createElement('button');b.className='btn';b.textContent='💾 儲存修改';box.querySelector('.competitionActions').prepend(b);b.onclick=()=>updateRegistration(c,box)};
  if(cancel)cancel.onclick=()=>cancelRegistration(c,box);
}
function collectCustomFields(box){const out={};box.querySelectorAll('[data-reg-field]').forEach(x=>{const n=x.dataset.fieldName;if(n)out[n]=x.value.trim()});return out}
async function createMemberNotification(title,content){try{const uid=(await getCurrentUser())?.id;if(!uid)return;await fetch(SUPABASE_URL+'/rest/v1/notifications',{method:'POST',headers:{...auth(),Prefer:'return=minimal'},body:JSON.stringify([{user_id:uid,type:'比賽',title,content}])})}catch(e){console.error('通知建立失敗',e)}}
async function submitRegistration(c,box){
  const profile=await loadRegistrationProfile(); if(!profile){box.querySelector('[data-reg-msg]').textContent='請先登入。';return}
  const nickname=box.querySelector('[data-reg-nickname]')?.value.trim()||''; const note=box.querySelector('[data-reg-note]')?.value.trim()||null; if(!nickname){box.querySelector('[data-reg-msg]').textContent='請輸入暱稱。';return}
  const existing=await getMyRegistration(c.id); const custom_fields=collectCustomFields(box);
  const isReactivation=existing&&!['active','pending','approved'].includes(existing.status);
  const registrationPayload={member_no:profile.member_no,nickname,email:profile.email,note,custom_fields};
  // Reactivation uses an RPC that locks the competition before the registration row.
  const url=isReactivation
    ?SUPABASE_URL+'/rest/v1/rpc/reactivate_competition_registration'
    :SUPABASE_URL+'/rest/v1/competition_registrations'+(existing?'?id=eq.'+encodeURIComponent(existing.id):'');
  const opts=isReactivation
    ?{method:'POST',headers:{...auth(),Prefer:'return=representation'},body:JSON.stringify({p_competition_id:c.id,p_nickname:nickname,p_note:note,p_custom_fields:custom_fields})}
    :existing
      ?{method:'PATCH',headers:{...auth(),Prefer:'return=representation'},body:JSON.stringify(registrationPayload)}
      :{method:'POST',headers:{...auth(),Prefer:'return=representation'},body:JSON.stringify({competition_id:c.id,user_id:profile.id,member_no:profile.member_no,nickname,email:profile.email,note,custom_fields,status:'active'})};
  const r=await fetch(url,opts); const d=await r.json().catch(()=>({})); const msgEl=box.querySelector('[data-reg-msg]');
  if(!r.ok){msgEl.textContent='❌ '+(d.message||d.hint||'報名失敗，請稍後再試。');return}
  const resultStatus=(Array.isArray(d)?d[0]?.status:d?.status)||null;
  const successMessage=resultStatus==='pending'?'✅ 已送出報名，等待管理員審核。':resultStatus==='approved'?'✅ '+(existing?'已重新報名並通過！':'報名成功！'):'✅ '+(existing?'報名資料已重新送出。':'報名已送出。');
  const notificationMessage=resultStatus==='pending'?'報名已送出，等待管理員審核。':resultStatus==='approved'?'報名已成功。':'報名已送出，請查看報名狀態。';
  await createMemberNotification('📝 '+c.name+' 報名結果',notificationMessage);
  await prepareRegistrationBox(c,box);
  const refreshedMsg=box.querySelector('[data-reg-msg]');
  if(refreshedMsg)refreshedMsg.textContent=successMessage;
  loadMyCompetitions();
}
async function updateRegistration(c,box){
  const nickname=box.querySelector('[data-reg-nickname]')?.value.trim()||''; const note=box.querySelector('[data-reg-note]')?.value.trim()||null; if(!nickname){box.querySelector('[data-reg-msg]').textContent='請輸入暱稱。';return}
  const uid=(await getCurrentUser())?.id;if(!uid)return; const custom_fields=collectCustomFields(box);
  const r=await fetch(SUPABASE_URL+'/rest/v1/competition_registrations?competition_id=eq.'+encodeURIComponent(c.id)+'&user_id=eq.'+encodeURIComponent(uid)+'&status=in.(active,pending,approved)',{method:'PATCH',headers:{...auth(),Prefer:'return=minimal'},body:JSON.stringify({nickname,note,custom_fields})});
  box.querySelector('[data-reg-msg]').textContent=r.ok?'✅ 報名資料已更新。':'❌ 更新失敗，請稍後再試。'; if(r.ok)await prepareRegistrationBox(c,box); if(r.ok)loadMyCompetitions();
}
async function cancelRegistration(c,box){
  if(!confirm('確定要取消這場活動的報名嗎？'))return; const uid=(await getCurrentUser())?.id;if(!uid)return;
  const r=await fetch(SUPABASE_URL+'/rest/v1/competition_registrations?competition_id=eq.'+encodeURIComponent(c.id)+'&user_id=eq.'+encodeURIComponent(uid)+'&status=in.(active,pending,approved)',{method:'PATCH',headers:{...auth(),Prefer:'return=minimal'},body:JSON.stringify({status:'cancelled',cancelled_at:new Date().toISOString()})});
  box.querySelector('[data-reg-msg]').textContent=r.ok?'✅ 已取消報名。':'❌ 取消失敗，請稍後再試。'; if(r.ok){await createMemberNotification('📝 '+c.name+' 已取消報名','你的報名已取消。');await prepareRegistrationBox(c,box);loadMyCompetitions();}
}

async function loadCompetitionPage(){
  const box=$('competitionList');
  if(!box||!configured())return;
  const h=auth();
  const params=new URLSearchParams(location.search);
  const id=params.get('id');
  const category=params.get('category');
  const status=params.get('status');
  await loadLeaderboard(category);
  let url=SUPABASE_URL+'/rest/v1/competitions?select=*&published=eq.true&order=event_date.desc,created_at.desc';
  if(id)url+='&id=eq.'+encodeURIComponent(id);
  else if(category)url+='&category=eq.'+encodeURIComponent(category);
  const r=await fetch(url,{headers:h});
  let comps=r.ok?await r.json():[];
  if(status&&['upcoming','today','ended'].includes(status))comps=comps.filter(c=>competitionStatus(c.event_date).key===status);
  comps.sort((a,b)=>{
    const rank={upcoming:0,today:1,unknown:2,ended:3};
    const ra=rank[competitionStatus(a.event_date).key]??2, rb=rank[competitionStatus(b.event_date).key]??2;
    if(ra!==rb)return ra-rb;
    return String(b.event_date||'').localeCompare(String(a.event_date||''))||String(b.created_at||'').localeCompare(String(a.created_at||''));
  });
  if(!comps.length){box.innerHTML='<div class="empty">目前沒有符合條件的活動／比賽。</div>';return}
  const all=[];
  for(const c of comps){
    const rr=await fetch(SUPABASE_URL+'/rest/v1/competition_results?select=*&competition_id=eq.'+encodeURIComponent(c.id)+'&order=place.asc',{headers:h});
    const results=rr.ok?await rr.json():[];
    const regBox=(visitorToken()&&competitionStatus(c.event_date).key!=='ended')?'<div id="reg-'+esc(c.id)+'" class="registrationBox"><div class="loading">正在載入報名資訊…</div></div>':'';
    all.push('<section class="competitionCard"><div class="competitionHeader"><div><div class="date">'+esc(c.category||'未分類')+' · '+esc(c.event_date||'未設定日期')+' '+competitionStatusBadge(c.event_date)+'</div><h2>'+esc(c.name)+'</h2></div></div>'+(c.description?'<p class="sub">'+esc(c.description).replace(/\n/g,'<br>')+'</p>':'')+regBox+checkinBox(c)+'<div class="competitionResults">'+(results.length?results.map(competitionResultCard).join(''):'<div class="empty">這場比賽尚未輸入成績。</div>')+'</div></section>');
  }
  box.innerHTML=all.join('');
  for(const c of comps){
    const rb=$('reg-'+c.id);if(rb)await prepareRegistrationBox(c,rb);
    const cb=box.querySelector('[data-checkin-competition="'+CSS.escape(String(c.id))+'"]');if(cb)bindCheckinBox(c,cb);
  }
  await autoCheckinFromUrl(comps);
}
async function autoCheckinFromUrl(comps){
  const params=new URLSearchParams(location.search);if(params.get('checkin')!=='1')return;
  const code=params.get('code')||'';if(!code)return;const id=params.get('id');const c=(comps||[]).find(x=>String(x.id)===String(id));if(!c)return;
  const box=document.querySelector('[data-checkin-competition="'+CSS.escape(String(c.id))+'"]');if(!box)return;
  const input=box.querySelector('[data-checkin-code]');if(input){input.value=code;}
  const btn=box.querySelector('[data-checkin-submit]');if(btn&&!btn.disabled&&visitorToken())setTimeout(()=>checkinCompetition(c.id,box),250);
}




function orderStatusLabel(status){return {pending_payment:'🟡 待付款',paid:'🟢 已付款',completed:'✅ 已完成',cancelled:'⚪ 已取消'}[status]||status||'—'}
async function loadMyOrders(){
  const box=$('myOrders'); if(!box)return;
  if(!visitorToken()){box.innerHTML='<div class="empty">請先登入會員。</div>';return}
  box.innerHTML='<div class="loading">正在載入訂單…</div>';
  try{
    const uid=(await getCurrentUser())?.id;
    if(!uid){box.innerHTML='<div class="empty">登入狀態已失效，請重新登入。</div>';return}
    const r=await fetch(SUPABASE_URL+'/rest/v1/orders?select=id,order_no,status,payment_method,total_amount,created_at,paid_at,completed_at,cancelled_at,order_items(id,product_name,unit_price,quantity,subtotal)&user_id=eq.'+encodeURIComponent(uid)+'&order=created_at.desc',{headers:auth()});
    const rows=r.ok?await r.json():[];
    if(!rows.length){box.innerHTML='<div class="empty">目前還沒有訂單。</div>';return}
    box.innerHTML=rows.map(o=>'<article class="notice orderCard"><div class="date">'+esc(o.order_no)+' · '+orderStatusLabel(o.status)+'</div><h3>🧾 訂單</h3><div class="orderItems">'+(o.order_items||[]).map(i=>'<div class="orderItem"><span>'+esc(i.product_name)+' × '+esc(i.quantity)+'</span><b>NT$ '+Number(i.subtotal||0).toLocaleString()+'</b></div>').join('')+'</div><p><b>付款方式：</b>線下現金　·　<b>應付：</b>NT$ '+Number(o.total_amount||0).toLocaleString()+'</p><small>建立時間：'+esc(new Date(o.created_at).toLocaleString('zh-TW'))+(o.paid_at?'　· 收款：'+esc(new Date(o.paid_at).toLocaleString('zh-TW')):'')+'</small></article>').join('');
  }catch(e){console.error(e);box.innerHTML='<div class="empty">目前無法載入訂單。</div>'}
}

async function loadMyOverview(){
  if(!$('myOverviewPanel')||!visitorToken()||!configured())return;
  const uid=(await getCurrentUser())?.id;if(!uid)return;
  const h=auth();
  try{
    const [regR,notR,couponR,ticketR]=await Promise.all([
      fetch(SUPABASE_URL+'/rest/v1/competition_registrations?select=id,status&user_id=eq.'+encodeURIComponent(uid)+'&status=in.(active,pending,approved)',{headers:h}),
      fetch(SUPABASE_URL+'/rest/v1/notifications?select=id&user_id=eq.'+encodeURIComponent(uid)+'&read_at=is.null',{headers:h}),
      fetch(SUPABASE_URL+'/rest/v1/coupons?select=id,used,expires_at&order=created_at.desc',{headers:h}),
      fetch(SUPABASE_URL+'/rest/v1/support_tickets?select=id,status&order=created_at.desc',{headers:h})
    ]);
    const regs=regR.ok?await regR.json():[];
    const unread=notR.ok?await notR.json():[];
    const coupons=couponR.ok?await couponR.json():[];
    const tickets=ticketR.ok?await ticketR.json():[];
    const now=Date.now();
    const usableCoupons=coupons.filter(c=>!c.used&&(!c.expires_at||new Date(c.expires_at).getTime()>=now));
    const openTickets=tickets.filter(t=>t.status!=='closed');
    $('overviewCompetitionCount').textContent=regs.length;
    $('overviewCompetitionText').textContent=regs.length?'有 '+regs.length+' 個進行中的報名':'目前沒有進行中的報名';
    $('overviewUnreadCount').textContent=unread.length;
    $('overviewNotificationText').textContent=unread.length?'有新的通知':'目前沒有未讀通知';
    $('overviewCouponCount').textContent=usableCoupons.length;
    $('overviewCouponText').textContent=usableCoupons.length?'張優惠券可以使用':'目前沒有可用優惠券';
    $('overviewSupportCount').textContent=openTickets.length;
    $('overviewSupportText').textContent=openTickets.length?'個客服案件處理中':'目前沒有待處理案件';
  }catch(e){
    console.error('會員中心總覽載入失敗:',e);
  }
}

function showGrowthToast(title,content){
  let box=document.getElementById('growthToast');
  if(!box){box=document.createElement('div');box.id='growthToast';box.className='growthToast';document.body.appendChild(box);}
  box.innerHTML='<strong>'+esc(title)+'</strong><span>'+esc(content)+'</span>';
  box.classList.add('show'); clearTimeout(window.__growthToastTimer); window.__growthToastTimer=setTimeout(()=>box.classList.remove('show'),4500);
}

async function loadMyGrowth(){
  const panel=$('myGrowthPanel'); if(!panel||!visitorToken()||!configured())return;
  try{
    const u=await getCurrentUser(); if(!u)return;
    // 記錄今日活躍，讓連續登入／活躍成就可以即時判定。
    const activityR=await fetch(SUPABASE_URL+'/rest/v1/rpc/record_growth_activity',{method:'POST',headers:{...auth(),Prefer:'return=representation'},body:'{}'});
    const activity=activityR.ok?await activityR.json():{};
    if(Number(activity?.new_achievements||0)>0){ showGrowthToast('🏆 成就解鎖！','你剛剛解鎖了 '+Number(activity.new_achievements)+' 個新成就。'); }
    // 先執行可自動完成的任務與成就，再重新讀取積分／等級，避免畫面顯示舊資料。
    const tr0=await fetch(SUPABASE_URL+'/rest/v1/growth_tasks?select=*&order=created_at.asc',{headers:auth()});
    const tasks=tr0.ok?await tr0.json():[];
    for(const task of tasks){
      await fetch(SUPABASE_URL+'/rest/v1/rpc/complete_growth_task',{method:'POST',headers:{...auth(),Prefer:'return=representation'},body:JSON.stringify({p_task_code:task.code})}).catch(()=>{});
    }
    // 成就由 record_growth_activity() 在資料庫內安全檢查；
    // 積分發放時也會由 award_growth_points() 重新計算等級。
    // 不從會員前端直接呼叫接受任意 user_id 的內部 RPC。

    const pr=await fetch(SUPABASE_URL+'/rest/v1/profiles?id=eq.'+encodeURIComponent(u.id)+'&select=growth_points,growth_level,nickname',{headers:auth()});
    const p=pr.ok?(await pr.json())[0]:null;
    const lr=await fetch(SUPABASE_URL+'/rest/v1/growth_levels?select=*&order=min_points.asc',{headers:auth()});
    const levels=lr.ok?await lr.json():[]; const lvl=levels.find(x=>x.code===(p?.growth_level||'newbie'))||levels[0];
    const pts=Number(p?.growth_points||0), next=levels.find(x=>x.min_points>pts);
    const pct=next?Math.min(100,Math.max(0,Math.round((pts-(lvl?.min_points||0))/Math.max(1,next.min_points-(lvl?.min_points||0))*100))):100;
    $('growthSummary').innerHTML='<div class="growthLevelCard"><div class="growthBigIcon">'+esc(lvl?.icon||'💎')+'</div><div><div class="growthLabel">目前等級</div><h3>'+esc(lvl?.name||'新手')+'</h3><b>💎 '+pts+' 積分</b><div class="growthProgress"><i style="width:'+pct+'%"></i></div><small>'+(next?'距離 '+esc(next.name)+' 還差 '+(next.min_points-pts)+' 分':'已達目前最高等級')+'</small></div></div>';
    const ur=await fetch(SUPABASE_URL+'/rest/v1/growth_user_tasks?user_id=eq.'+encodeURIComponent(u.id)+'&select=task_id,progress,completed_at',{headers:auth()}); const uts=ur.ok?await ur.json():[]; const um=new Map(uts.map(x=>[x.task_id,x]));
    $('growthTasks').innerHTML=tasks.map(x=>{const s=um.get(x.id)||{progress:0};return '<div class="growthItem"><div><b>'+esc(x.title)+'</b><p>'+esc(x.description||'')+'</p><small>獎勵 💎 '+x.reward_points+' · 進度 '+Math.min(s.progress||0,x.requirement_count)+'/'+x.requirement_count+'</small></div><span>'+ (s.completed_at?'✅ 已完成':'🎯 進行中')+'</span></div>'}).join('')||'<div class="empty">目前沒有任務。</div>';
    const ar=await fetch(SUPABASE_URL+'/rest/v1/growth_achievements?select=*&order=created_at.asc',{headers:auth()}); const ach=ar.ok?await ar.json():[];
    const ua=await fetch(SUPABASE_URL+'/rest/v1/growth_user_achievements?user_id=eq.'+encodeURIComponent(u.id)+'&select=achievement_id,unlocked_at',{headers:auth()}); const uas=ua.ok?await ua.json():[]; const am=new Map(uas.map(x=>[x.achievement_id,x]));
    $('growthAchievements').innerHTML=ach.map(x=>{const a=am.get(x.id);const hiddenLocked=x.hidden&&!a;const icon=hiddenLocked?'🔒':(x.icon||'🏆');const title=hiddenLocked?'？？？':x.title;const desc=hiddenLocked?'這是一個隱藏成就，自己探索看看吧！':(x.description||'');const rarity={common:'普通',rare:'稀有',epic:'史詩',legendary:'傳說'}[x.rarity]||'普通';const cond=hiddenLocked?'解鎖條件：？？？':('解鎖條件：'+esc(x.requirement_count)+' '+esc(x.achievement_type==='points'?'積分':x.achievement_type==='result_place'?'次冠軍':x.achievement_type==='active_days'?'活躍天數':x.achievement_type==='login_streak'?'連續活躍':'次數'));return '<div class="growthItem achievementItem'+(hiddenLocked?' hiddenAchievement':'')+'"><div><b>'+esc(icon)+' '+esc(title)+'</b><p>'+esc(desc)+'</p><small>'+esc(rarity)+' · '+cond+(x.reward_points&&!hiddenLocked?' · 獎勵 💎 '+x.reward_points:'')+'</small></div><span>'+ (a?'🏆 已解鎖':(hiddenLocked?'🥚 待發現':'🔒 未解鎖'))+'</span></div>'}).join('')||'<div class="empty">目前沒有成就。</div>';
    const hr=await fetch(SUPABASE_URL+'/rest/v1/growth_point_transactions?user_id=eq.'+encodeURIComponent(u.id)+'&select=amount,reason,source_type,created_at&order=created_at.desc&limit=30',{headers:auth()}); const hist=hr.ok?await hr.json():[];
    $('growthHistory').innerHTML=hist.map(x=>'<div class="growthHistoryRow"><span>'+new Date(x.created_at).toLocaleString('zh-TW')+'</span><b class="'+(x.amount>0?'growthPlus':'growthMinus')+'">'+(x.amount>0?'+':'')+x.amount+' 💎</b><em>'+esc(x.reason)+'</em></div>').join('')||'<div class="empty">目前還沒有積分紀錄。</div>';
    const monthStart=new Date(); monthStart.setDate(1); monthStart.setHours(0,0,0,0); const ms=monthStart.toISOString();
    const [regm,resm]=await Promise.all([fetch(SUPABASE_URL+'/rest/v1/competition_registrations?select=id,created_at,status&user_id=eq.'+encodeURIComponent(u.id)+'&created_at=gte.'+encodeURIComponent(ms),{headers:auth()}),fetch(SUPABASE_URL+'/rest/v1/competition_results?select=id,place,created_at&user_id=eq.'+encodeURIComponent(u.id)+'&created_at=gte.'+encodeURIComponent(ms),{headers:auth()})]);
    const regsMonth=regm.ok?await regm.json():[], resultsMonth=resm.ok?await resm.json():[], wins=resultsMonth.filter(x=>Number(x.place)===1).length;
    const monthPoints=hist.filter(x=>new Date(x.created_at)>=monthStart&&Number(x.amount)>0).reduce((a,x)=>a+Number(x.amount),0); const completedTasks=tasks.filter(t=>(um.get(t.id)||{}).completed_at).length; const unlockedAchievements=uas.length; const activeTasks=tasks.filter(t=>t.active && (!t.start_at||new Date(t.start_at)<=new Date()) && (!t.end_at||new Date(t.end_at)>=new Date())).length;
    $('growthStats').innerHTML='<div class="growthStatCard"><b>'+regsMonth.filter(x=>['active','pending','approved'].includes(x.status)).length+'</b><span>本月參與</span></div><div class="growthStatCard"><b>'+resultsMonth.length+'</b><span>本月成績</span></div><div class="growthStatCard"><b>'+wins+'</b><span>本月冠軍</span></div><div class="growthStatCard"><b>'+monthPoints+'</b><span>本月獲得積分</span></div>';
    const nextText=next?('距離 '+esc(next.name)+' 還差 '+(next.min_points-pts)+' 分'):'已達目前最高等級'; const pctText=next?Math.round(pct)+'%':'100%';
    $('growthDashboardDetail').innerHTML='<div class="growthDashGrid"><div class="growthDashCard"><b>🎯 任務</b><strong>'+completedTasks+' / '+activeTasks+'</strong><span>目前完成的啟用任務</span></div><div class="growthDashCard"><b>🏆 成就</b><strong>'+unlockedAchievements+' / '+ach.length+'</strong><span>已解鎖成就</span></div><div class="growthDashCard"><b>🔥 活躍</b><strong>'+Number(activity?.active_days||0)+' 天</strong><span>本月活躍 · 連續 '+Number(activity?.login_streak||0)+' 天</span></div><div class="growthDashCard"><b>📜 最近積分</b><strong>'+((hist[0]?.amount>0?'+':'')+(hist[0]?.amount||0))+' 💎</strong><span>'+esc(hist[0]?.reason||'尚無紀錄')+'</span></div><div class="growthDashCard"><b>⭐ 等級進度</b><strong>'+pctText+'</strong><span>'+nextText+'</span></div></div>';
  }catch(e){console.error('會員成長載入失敗:',e);$('growthSummary').innerHTML='<div class="empty">❌ 無法載入會員成長資料。</div>'}
}


function rewardLevelRank(code){return {newbie:0,bronze:1,silver:2,gold:3,diamond:4}[code]??0}
const rewardCategoryNames={cash:'現金折抵',discount:'折扣優惠',gift:'贈品',other:'其他'};
function rewardStatusText(r, pts){
  const now=new Date();
  if(!r.enabled) return ['⚪ 已停用','disabled'];
  if(r.available_from && new Date(r.available_from)>now) return ['🕒 尚未開始','scheduled'];
  if(r.available_until && new Date(r.available_until)<now) return ['⚪ 已結束','expired'];
  if(r.total_limit!=null && Number(r.redeemed_count||0)>=Number(r.total_limit)) return ['🔴 已兌換完','soldout'];
  if(r.required_achievement_id && !r.required_achievement_unlocked) return ['🔒 需解鎖成就','locked'];
  if(rewardLevelRank(r.min_level)>rewardLevelRank(r.user_level||'newbie')) return ['🔒 等級不足','locked'];
  if(Number(pts)<Number(r.point_cost||0)) return ['💎 積分不足','insufficient'];
  if(r.user_limit!=null && Number(r.user_redeemed_count||0)>=Number(r.user_limit)) return ['⛔ 已達個人上限','limit'];
  return ['🟢 可兌換','available'];
}
function rewardCard(r, pts){
  const [status,cls]=rewardStatusText(r,pts); const can=cls==='available';
  const cost=Number(r.point_cost||0).toLocaleString();
  const limit=r.user_limit!=null?'每人最多 '+r.user_limit+' 次':'';
  const stock=r.total_limit!=null?'剩餘 '+Math.max(0,Number(r.total_limit)-Number(r.redeemed_count||0))+' 份':'';
  const period=(r.available_from||r.available_until)?'活動：'+(r.available_from?String(r.available_from).slice(0,10):'即日起')+' ～ '+(r.available_until?String(r.available_until).slice(0,10):'不限') : '';
  return '<article class="rewardCard '+cls+'" data-reward-category="'+esc(r.category||'other')+'"><div class="rewardTop"><span>'+esc(r.icon||'🎁')+'</span><span class="rewardStatus '+cls+'">'+esc(status)+'</span></div><div class="date">'+esc(rewardCategoryNames[r.category]||'其他')+'</div><h3>'+esc(r.title)+'</h3><p>'+esc(r.description||'')+'</p>'+(r.discount?'<strong class="rewardDiscount">'+esc(r.discount)+'</strong>':'')+'<div class="rewardMeta"><b>💎 '+cost+' 點</b><span>'+esc([limit,stock].filter(Boolean).join(' · '))+'</span></div>'+(period?'<div class="date">'+esc(period)+'</div>':'')+'<button class="btn '+(can?'':'secondary')+'" type="button" '+(can?'':'disabled')+' data-redeem-reward="'+esc(r.id)+'">'+(can?'🎁 立即兌換':'目前不可兌換')+'</button></article>';
}
async function loadMyRewards(){
  const box=$('rewardList'); if(!box||!visitorToken()||!configured())return;
  try{
    const u=await getCurrentUser(); if(!u)return;
    const [pr,rr,ur,ar]=await Promise.all([
      fetch(SUPABASE_URL+'/rest/v1/profiles?id=eq.'+encodeURIComponent(u.id)+'&select=growth_points,growth_level',{headers:auth()}),
      fetch(SUPABASE_URL+'/rest/v1/growth_rewards?select=*&enabled=eq.true&order=sort_order.asc,created_at.asc',{headers:auth()}),
      fetch(SUPABASE_URL+'/rest/v1/growth_reward_redemptions?user_id=eq.'+encodeURIComponent(u.id)+'&select=reward_id,status,created_at,coupon_id&order=created_at.desc',{headers:auth()}),
      fetch(SUPABASE_URL+'/rest/v1/growth_user_achievements?user_id=eq.'+encodeURIComponent(u.id)+'&select=achievement_id',{headers:auth()})
    ]);
    const p=pr.ok?(await pr.json())[0]:null, rewards=rr.ok?await rr.json():[], reds=ur.ok?await ur.json():[], uas=ar.ok?await ar.json():[];
    const unlocked=new Set(uas.map(x=>x.achievement_id)); const counts={}; reds.forEach(x=>{if(x.status!=='cancelled')counts[x.reward_id]=(counts[x.reward_id]||0)+1});
    const pts=Number(p?.growth_points||0); const level=p?.growth_level||'newbie';
    $('rewardBalance').innerHTML='<div class="rewardBalanceCard"><div class="rewardBalanceIcon">💎</div><div><small>目前可用成長積分</small><strong>'+pts.toLocaleString()+'</strong><span>會員等級：'+esc(({newbie:'新手',bronze:'青銅會員',silver:'白銀會員',gold:'黃金會員',diamond:'鑽石會員'})[level]||level)+'</span></div></div>';
    const decorated=rewards.map(r=>({...r,user_level:level,user_redeemed_count:counts[r.id]||0,required_achievement_unlocked:!r.required_achievement_id||unlocked.has(r.required_achievement_id)}));
    box.innerHTML='<div class="rewardFilters"><button type="button" class="rewardFilter active" data-cat="all">全部</button>'+Object.entries(rewardCategoryNames).map(([k,v])=>'<button type="button" class="rewardFilter" data-cat="'+k+'">'+esc(v)+'</button>').join('')+'</div><div id="rewardCards" class="rewardGrid">'+(decorated.length?decorated.map(r=>rewardCard(r,pts)).join(''):'<div class="empty">目前還沒有可兌換的獎勵。</div>')+'</div>';
    const cards=$('rewardCards'); cards?.querySelectorAll('[data-redeem-reward]').forEach(b=>b.addEventListener('click',()=>redeemReward(b.dataset.redeemReward)));
    box.querySelectorAll('.rewardFilter').forEach(b=>b.addEventListener('click',()=>{box.querySelectorAll('.rewardFilter').forEach(x=>x.classList.remove('active'));b.classList.add('active');const cat=b.dataset.cat;cards?.querySelectorAll('.rewardCard').forEach(c=>c.classList.toggle('filterHidden',cat!=='all'&&c.dataset.rewardCategory!==cat))}));
    $('rewardHistory').innerHTML=reds.length?reds.map(x=>'<article class="notice"><div class="date">'+esc(new Date(x.created_at).toLocaleString('zh-TW'))+'</div><h3>🎁 '+esc(decorated.find(r=>r.id===x.reward_id)?.title||'會員獎勵')+'</h3><p>狀態：'+esc(x.status==='redeemed'?'已兌換':'處理中')+(x.coupon_id?' · 已產生優惠券':'')+'</p></article>').join(''):'<div class="empty">尚無兌換紀錄。</div>';
  }catch(e){console.error('獎勵中心載入失敗:',e);box.innerHTML='<div class="empty">❌ 無法載入獎勵中心。</div>'}
}
async function redeemReward(id){
  if(!visitorToken()||!id)return;
  if(!confirm('確定要使用成長積分兌換這項獎勵嗎？'))return;
  const r=await fetch(SUPABASE_URL+'/rest/v1/rpc/redeem_growth_reward',{method:'POST',headers:{...auth(),Prefer:'return=representation'},body:JSON.stringify({p_reward_id:id})});
  const d=await r.json().catch(()=>null);
  if(!r.ok){alert('❌ 兌換失敗：'+(d?.message||d?.hint||d?.details||('HTTP '+r.status)));return}
  alert('🎉 兌換成功！已將獎勵加入你的帳戶。');
  await loadMyRewards(); await loadMyOverview();
}

async function loadMyProfile(){
  const box=$('myProfile'); if(!box||!visitorToken()) return;
  const u=await getCurrentUser(); if(!u) return;
  const r=await fetch(SUPABASE_URL+'/rest/v1/profiles?id=eq.'+encodeURIComponent(u.id)+'&select=id,nickname,member_no,role,created_at',{headers:auth()});
  const a=r.ok?await r.json():[]; const p=a[0]; if(!p)return;
  const vr=await fetch(SUPABASE_URL+'/rest/v1/visitor_accounts?id=eq.'+encodeURIComponent(u.id)+'&select=active,is_active',{headers:auth()});
  const va=vr.ok?(await vr.json())[0]:null;
  if($('myAccountStatus'))$('myAccountStatus').textContent=va?.active===true&&va?.is_active===true?'🟢 啟用中':va?'⚪ 已停用':'無法確認狀態';
  if($('myMemberNo'))$('myMemberNo').textContent=p.member_no!=null?String(p.member_no).padStart(3,'0'):'—';
  if($('myEmail'))$('myEmail').textContent=u.email||'—';
  if($('myCreatedAt'))$('myCreatedAt').textContent=p.created_at?new Date(p.created_at).toLocaleDateString('zh-TW'):'—';
  if($('profileNickname'))$('profileNickname').value=p.nickname||'';
}
async function saveMyProfile(){
  if(!visitorToken())return;
  const nickname=$('profileNickname')?.value.trim()||'';
  if(!nickname){show('profileMsg','請輸入暱稱。');return}
  const r=await fetch(SUPABASE_URL+'/rest/v1/profiles?id=eq.'+encodeURIComponent((await getCurrentUser()).id),{method:'PATCH',headers:{...auth(),Prefer:'return=minimal'},body:JSON.stringify({nickname})});
  show('profileMsg',r.ok?'✅ 個人資料已更新。':'❌ 更新失敗，請稍後再試。');
}
async function changeMyPassword(){
  const pw=$('newPassword')?.value||'', pw2=$('newPassword2')?.value||'';
  if(pw.length<8){show('passwordMsg','密碼至少需要 8 碼。');return}
  if(pw!==pw2){show('passwordMsg','兩次輸入的密碼不一致。');return}
  const r=await fetch(SUPABASE_URL+'/auth/v1/user',{method:'PUT',headers:{...auth()},body:JSON.stringify({password:pw})});
  show('passwordMsg',r.ok?'✅ 密碼已更新。':'❌ 密碼更新失敗，請重新登入後再試。');
  if(r.ok){$('newPassword').value='';$('newPassword2').value='';}
}
async function loadMyActivityBadges(){
  const box=$('myActivityBadges'); if(!box||!visitorToken())return; const uid=(await getCurrentUser())?.id;if(!uid)return;
  const br=await fetch(SUPABASE_URL+'/rest/v1/activity_badges?select=id,code,title,description,icon,requirement_type,requirement_value,active&order=requirement_value.asc',{headers:auth()});
  const ur=await fetch(SUPABASE_URL+'/rest/v1/user_activity_badges?select=badge_id,unlocked_at&user_id=eq.'+encodeURIComponent(uid),{headers:auth()});
  const badges=br.ok?await br.json():[], unlocked=ur.ok?await ur.json():[], um=new Map(unlocked.map(x=>[x.badge_id,x]));
  box.innerHTML=badges.map(b=>{const u=um.get(b.id);return '<article class="notice"><div class="date">'+esc(b.icon||'🏅')+' '+(u?'已解鎖':'未解鎖')+'</div><h3>'+esc(b.title)+'</h3><p>'+esc(b.description||'')+' · 條件 '+esc(b.requirement_value)+'</p>'+(u?'<small>解鎖：'+esc(new Date(u.unlocked_at).toLocaleString('zh-TW'))+'</small>':'')+'</article>'}).join('')||'<div class="empty">目前沒有活動徽章。</div>';
}
async function loadMyActivityHistory(){
  const box=$('myActivityHistory');
  if(!box||!visitorToken())return;
  const uid=(await getCurrentUser())?.id;
  if(!uid){box.innerHTML='<div class="empty">無法確認登入會員，請重新登入後再試。</div>';return;}
  try{
    const [statsResponse,attendanceResponse]=await Promise.all([
      fetch(SUPABASE_URL+'/rest/v1/activity_member_stats?user_id=eq.'+encodeURIComponent(uid)+'&select=attended_count,late_count,no_show_count,activity_points',{headers:auth()}),
      fetch(SUPABASE_URL+'/rest/v1/competition_attendance?select=status,checked_in_at,points_awarded,completion_points_awarded,competitions(name,category,event_date)&user_id=eq.'+encodeURIComponent(uid)+'&order=created_at.desc&limit=100',{headers:auth()})
    ]);
    if(!statsResponse.ok){
      const detail=await statsResponse.text().catch(()=> '');
      throw new Error('活動統計讀取失敗（HTTP '+statsResponse.status+'）'+(detail?'：'+detail.slice(0,160):''));
    }
    const statsRows=await statsResponse.json();
    const s=Array.isArray(statsRows)?statsRows[0]:null;
    let rows=[];
    let attendanceWarning='';
    if(attendanceResponse.ok){
      const data=await attendanceResponse.json();
      rows=Array.isArray(data)?data:[];
    }else{
      console.warn('個人活動紀錄讀取失敗',attendanceResponse.status,await attendanceResponse.text().catch(()=> ''));
      attendanceWarning='<div class="empty">活動總覽已載入，但個別簽到紀錄暫時無法讀取。</div>';
    }
    box.innerHTML='<article class="notice"><h3>📊 活動總覽</h3><p>參加 <b>'+Number(s?.attended_count||0)+'</b> 場 · 遲到 '+Number(s?.late_count||0)+' 次 · 未到 '+Number(s?.no_show_count||0)+' 次 · 活動積分 <b>'+Number(s?.activity_points||0)+'</b></p></article>'+attendanceWarning+(rows.length?rows.map(x=>'<article class="notice"><div class="date">'+esc(x.competitions?.event_date||'')+' · '+esc(x.status==='checked_in'?'🟢 準時':x.status==='late'?'🟡 遲到':x.status==='no_show'?'🔴 未到':'⚪ 取消')+'</div><h3>'+esc(x.competitions?.name||'活動')+'</h3><p>簽到 '+Number(x.points_awarded||0)+' 點 · 完成 '+Number(x.completion_points_awarded||0)+' 點</p></article>').join(''):'<div class="empty">尚無活動履歷。</div>');
  }catch(e){
    console.error('個人活動履歷載入失敗：',e);
    box.innerHTML='<div class="empty">無法載入活動履歷：'+esc(e?.message||'請稍後再試')+'</div>';
  }
}
async function loadActivityLeaderboard(){
  const box=$('activityLeaderboardList'),summary=$('activityLeaderboardSummary'); if(!box||!configured())return; box.innerHTML='<div class="loading">正在整理活動達人榜…</div>';
  const r=await fetch(SUPABASE_URL+'/rest/v1/activity_public_leaderboard?select=nickname,attended_count,activity_points&order=activity_points.desc,attended_count.desc&limit=100',{headers:{apikey:SUPABASE_ANON_KEY}});
  if(!r.ok){
    if(summary)summary.innerHTML='';
    box.innerHTML='<div class="empty">活動排行榜暫時無法載入，請稍後再試。</div>';
    return;
  }
  const rows=await r.json();
  if(summary)summary.innerHTML='<div class="leaderboardStat"><b>'+rows.length+'</b><span>活動會員</span></div><div class="leaderboardStat"><b>'+rows.reduce((n,x)=>n+Number(x.attended_count||0),0)+'</b><span>累計出席</span></div><div class="leaderboardStat"><b>'+rows.reduce((n,x)=>n+Number(x.activity_points||0),0)+'</b><span>活動積分</span></div>';
  box.innerHTML=rows.length?rows.slice(0,20).map((x,i)=>'<article class="leaderboardRow'+(i<3?' topRank':'')+'"><div class="leaderboardRank">'+(i===0?'🥇':i===1?'🥈':i===2?'🥉':'🏅')+' <b>#'+(i+1)+'</b></div><div class="leaderboardPlayer"><h3>'+esc(x.nickname||'會員')+'</h3><div class="leaderboardMeta">活動積分 <b>'+Number(x.activity_points||0)+'</b> · 出席 '+Number(x.attended_count||0)+' 場</div></div></article>').join(''):'<div class="empty">目前還沒有活動達人榜資料。</div>';
}
async function loadMyCompetitions(){
  const box=$('myCompetitions'); if(!box||!visitorToken())return;
  const uid=(await getCurrentUser())?.id;if(!uid)return;
  const r=await fetch(SUPABASE_URL+'/rest/v1/competition_registrations?select=*,competitions(id,name,category,event_date,description,published)&user_id=eq.'+encodeURIComponent(uid)+'&order=created_at.desc',{headers:auth()});
  const ar=await fetch(SUPABASE_URL+'/rest/v1/competition_attendance?select=*,competitions(id,name,category,event_date)&user_id=eq.'+encodeURIComponent(uid)+'&order=created_at.desc',{headers:auth()}); const attendance=ar.ok?await ar.json():[]; if($('myActivitySummary'))$('myActivitySummary').innerHTML='<div class="competitionSummaryItem"><b>'+attendance.filter(x=>['checked_in','late'].includes(x.status)).length+'</b><span>已參加</span></div><div class="competitionSummaryItem"><b>'+attendance.reduce((n,x)=>n+Number(x.points_awarded||0),0)+'</b><span>簽到積分</span></div><div class="competitionSummaryItem"><b>'+attendance.length+'</b><span>簽到紀錄</span></div>'; if($('myAttendance'))$('myAttendance').innerHTML=attendance.length?attendance.slice(0,10).map(x=>'<article class="notice"><div class="date">'+esc(x.competitions?.event_date||'')+' · '+esc(x.status==='checked_in'?'🟢 已簽到':x.status==='late'?'🟡 遲到':x.status==='no_show'?'🔴 未到':'⚪ 取消')+'</div><h3>'+esc(x.competitions?.name||'活動')+'</h3><p>簽到積分：<b>'+esc(x.points_awarded||0)+'</b> · '+esc(x.checked_in_at?new Date(x.checked_in_at).toLocaleString('zh-TW'):'—')+'</p></article>').join(''):'<div class="empty">目前還沒有簽到紀錄。</div>';
  const regs=r.ok?await r.json():[];
  const rr=await fetch(SUPABASE_URL+'/rest/v1/competition_results?select=id,competition_id,place,score,prize,player_name&user_id=eq.'+encodeURIComponent(uid)+'&order=created_at.desc',{headers:auth()});
  const results=rr.ok?await rr.json():[];
  const resultByComp=new Map(results.map(x=>[x.competition_id,x]));
  box.innerHTML=regs.length?regs.map(x=>{const res=resultByComp.get(x.competition_id);return '<article class="notice"><div class="date">'+esc(x.competitions?.category||'')+' · '+esc(x.competitions?.event_date||'未設定日期')+' '+competitionStatusBadge(x.competitions?.event_date)+'</div><h3>📝 '+esc(x.competitions?.name||'活動／比賽')+'</h3><p><b>報名狀態：</b>'+esc(registrationStatusText(x.status))+'　<b>報名暱稱：</b>'+esc(x.nickname||'')+(x.note?'　<b>備註：</b>'+esc(x.note):'')+'</p>'+(res?'<p>🏆 <b>成績：</b>第 '+esc(res.place)+' 名'+(res.score!=null?'　分數 '+esc(res.score):'')+(res.prize?'　獎項 '+esc(res.prize):'')+'</p>':'')+'</article>'}).join(''):'<div class="empty">目前還沒有報名或比賽紀錄。</div>'; await loadMyActivityBadges(); await loadMyActivityHistory();
}
async function loadMyAwards(){
  const box=$('myAwards'); if(!box||!visitorToken())return;
  const r=await fetch(SUPABASE_URL+'/rest/v1/competition_results?select=id,place,score,prize,player_name,competitions(name,category,event_date)&user_id=eq.'+encodeURIComponent((await getCurrentUser()).id)+'&or=(prize.not.is.null,place.lte.3)&order=created_at.desc',{headers:auth()});
  const rows=r.ok?await r.json():[];
  const awards=rows.filter(x=>x.prize||Number(x.place)<=3);
  box.innerHTML=awards.length?awards.map(x=>'<article class="notice"><div class="date">'+(Number(x.place)===1?'🥇':Number(x.place)===2?'🥈':Number(x.place)===3?'🥉':'🏅')+' '+esc(x.competitions?.category||'')+' · '+esc(x.competitions?.event_date||'')+'</div><h3>'+esc(x.competitions?.name||'比賽')+'</h3><p><b>名次：</b>'+esc(x.place)+(x.prize?'　<b>獎項：</b>'+esc(x.prize):'')+'</p></article>').join(''):'<div class="empty">目前還沒有獎項紀錄。</div>';
}
let myNotificationRows=[];
function notificationIcon(type){return type==='比賽'?'🏆':type==='優惠券'?'🎟️':type==='客服'?'💬':type==='成長'?'💎':'📢'}
async function loadNotificationBadge(){
  const btn=document.querySelector('.myNavMenu')?.previousElementSibling;
  if(!btn||!visitorToken()||!configured())return;
  const uid=(await getCurrentUser())?.id;if(!uid)return;
  const r=await fetch(SUPABASE_URL+'/rest/v1/notifications?select=id&user_id=eq.'+encodeURIComponent(uid)+'&read_at=is.null',{headers:auth()});
  const rows=r.ok?await r.json():[];
  let badge=btn.querySelector('.notificationBadge');
  if(rows.length){if(!badge){badge=document.createElement('span');badge.className='notificationBadge';btn.appendChild(badge)}badge.textContent=rows.length>99?'99+':String(rows.length)}else if(badge)badge.remove();
}
function renderMyNotifications(){
  const box=$('myNotifications'); if(!box)return;
  const filter=$('notificationFilter')?.value||'all';
  const rows=filter==='unread'?myNotificationRows.filter(x=>!x.read_at):filter==='read'?myNotificationRows.filter(x=>x.read_at):myNotificationRows;
  const unread=myNotificationRows.filter(x=>!x.read_at).length;
  const summary=$('notificationSummary');
  if(summary)summary.textContent='共 '+myNotificationRows.length+' 則通知 · 未讀 '+unread+' 則';
  box.innerHTML=rows.length?rows.map(x=>'<article class="notice '+(x.read_at?'':'unreadNotice')+'"><div class="date">'+(x.read_at?'':'🔴 未讀 · ')+notificationIcon(x.type)+' '+esc(x.type||'一般')+' · '+esc(String(x.created_at||'').slice(0,16).replace('T',' '))+'</div><h3>'+esc(x.title||'（未命名通知）')+'</h3><p>'+esc(x.content||'').replace(/\n/g,'<br>')+'</p>'+((x.type==='客服'&&x.ticket_id)?'<button class="btn secondary notificationTicketBtn" type="button" data-ticket-notice="'+esc(x.ticket_id)+'" data-notice="'+esc(x.id)+'">💬 查看客服案件</button> ':'')+(!x.read_at?'<button class="markRead" type="button" data-notice="'+esc(x.id)+'">標記已讀</button>':'')+'</article>').join(''):'<div class="empty">'+(filter==='unread'?'目前沒有未讀通知。':filter==='read'?'目前沒有已讀通知。':'目前沒有通知。')+'</div>';
  box.querySelectorAll('.markRead').forEach(b=>b.addEventListener('click',()=>markNotificationRead(b.dataset.notice)));
  box.querySelectorAll('[data-ticket-notice]').forEach(b=>b.addEventListener('click',async()=>{await markNotificationRead(b.dataset.notice);showMySection('mySupportPanel');location.hash='mySupportPanel';}));
}
async function loadMyNotifications(){
  const box=$('myNotifications');
  if(!box)return;
  const summary=$('notificationSummary');
  if(!configured()){
    if(summary)summary.textContent='系統設定未完成';
    box.innerHTML='<div class="empty">通知服務目前尚未設定，請稍後再試。</div>';
    return;
  }
  if(!visitorToken()){
    if(summary)summary.textContent='尚未登入';
    box.innerHTML='<div class="empty">請先登入會員，再查看通知。</div>';
    return;
  }
  box.innerHTML='<div class="loading">正在載入通知…</div>';
  if(summary)summary.textContent='正在載入…';
  try{
    const user=await getCurrentUser();
    if(!user?.id)throw new Error('無法確認登入會員，請重新登入後再試。');
    const r=await fetch(SUPABASE_URL+'/rest/v1/notifications?select=*&user_id=eq.'+encodeURIComponent(user.id)+'&order=created_at.desc',{headers:auth()});
    if(!r.ok){
      const detail=await r.text().catch(()=> '');
      throw new Error('通知讀取失敗（HTTP '+r.status+'）'+(detail?'：'+detail.slice(0,180):''));
    }
    const rows=await r.json();
    if(!Array.isArray(rows))throw new Error('通知資料格式不正確。');
    myNotificationRows=rows;
    renderMyNotifications();
    loadNotificationBadge();
  }catch(e){
    console.error('我的通知載入失敗：',e);
    myNotificationRows=[];
    if(summary)summary.textContent='通知載入失敗';
    box.innerHTML='<div class="empty">無法載入通知：'+esc(e?.message||'未知錯誤')+'<br><button class="btn secondary" type="button" id="retryMyNotifications">重新載入</button></div>';
    $('retryMyNotifications')?.addEventListener('click',loadMyNotifications);
  }
}
async function markNotificationRead(id){
  if(!id)return;
  try{
    const user=await getCurrentUser();
    if(!user?.id)throw new Error('請重新登入。');
    const r=await fetch(SUPABASE_URL+'/rest/v1/notifications?id=eq.'+encodeURIComponent(id)+'&user_id=eq.'+encodeURIComponent(user.id),{method:'PATCH',headers:{...auth(),Prefer:'return=minimal'},body:JSON.stringify({read_at:new Date().toISOString()})});
    if(!r.ok)throw new Error('HTTP '+r.status);
    await loadMyNotifications();
  }catch(e){console.error('標記通知已讀失敗：',e);show('notificationMsg','❌ 標記已讀失敗，請重新整理後再試。');}
}
async function markAllNotificationsRead(){
  try{
    const user=await getCurrentUser();if(!user?.id)throw new Error('請重新登入。');
    const r=await fetch(SUPABASE_URL+'/rest/v1/notifications?user_id=eq.'+encodeURIComponent(user.id)+'&read_at=is.null',{method:'PATCH',headers:{...auth(),Prefer:'return=minimal'},body:JSON.stringify({read_at:new Date().toISOString()})});
    if(!r.ok)throw new Error('HTTP '+r.status);
    show('notificationMsg','✅ 已全部標記為已讀。');await loadMyNotifications();
  }catch(e){console.error('全部標記已讀失敗：',e);show('notificationMsg','❌ 操作失敗：'+esc(e?.message||'請稍後再試。'));}
}
async function deleteReadNotifications(){
  const count=myNotificationRows.filter(x=>x.read_at).length;
  if(!count){show('notificationMsg','目前沒有已讀通知可刪除。');return;}
  if(!confirm('確定刪除全部 '+count+' 則已讀通知？刪除後無法復原。'))return;
  try{
    const user=await getCurrentUser();if(!user?.id)throw new Error('請重新登入。');
    const r=await fetch(SUPABASE_URL+'/rest/v1/notifications?user_id=eq.'+encodeURIComponent(user.id)+'&read_at=not.is.null',{method:'DELETE',headers:{...auth(),Prefer:'return=minimal'}});
    if(!r.ok)throw new Error('HTTP '+r.status);
    show('notificationMsg','✅ 已刪除 '+count+' 則已讀通知。');await loadMyNotifications();
  }catch(e){console.error('刪除已讀通知失敗：',e);show('notificationMsg','❌ 刪除失敗：'+esc(e?.message||'請確認資料庫權限後再試。'));}
}

function searchTextScore(row, q, fields){
  const query=q.toLowerCase();
  let score=0;
  fields.forEach((key,i)=>{const v=String(row[key]??'').toLowerCase(); if(v.includes(query)) score += i===0?5:2;});
  return score;
}
function searchResultCard(item){
  const icon=item.type==='news'?'📢':item.type==='product'?'🛍️':'🏆';
  return '<article class="searchResult"><div class="date">'+icon+' '+esc(item.label)+'</div><h3><a href="'+esc(item.url)+'">'+esc(item.title)+'</a></h3>'+(item.meta?'<p class="searchMeta">'+esc(item.meta)+'</p>':'')+(item.text?'<p>'+esc(item.text).replace(/\n/g,'<br>')+'</p>':'')+'</article>';
}
async function runSiteSearch(){
  const input=$('siteSearchInput'), box=$('searchResults'), count=$('searchCount');
  if(!input||!box||!configured())return;
  const q=input.value.trim();
  if(!q){box.innerHTML='<div class="empty">請輸入關鍵字開始搜尋。</div>';if(count)count.textContent='';return}
  box.innerHTML='<div class="loading">正在搜尋全站內容…</div>'; if(count)count.textContent='';
  const h=auth();
  const now=encodeURIComponent(new Date().toISOString());
  const urls={
    news:SUPABASE_URL+'/rest/v1/announcements?select=id,title,content,date,category,link_url,published_at&published=eq.true&published_at=lte.'+now+'&order=pinned.desc,published_at.desc,created_at.desc&limit=1000',
    products:SUPABASE_URL+'/rest/v1/products?select=id,name,description,category,price&active=eq.true&order=created_at.desc&limit=1000',
    competitions:SUPABASE_URL+'/rest/v1/competitions?select=id,name,description,category,event_date&published=eq.true&order=event_date.desc,created_at.desc&limit=1000'
  };
  try{
    const [nr,pr,cr]=await Promise.all(Object.values(urls).map(u=>fetch(u,{headers:h})));
    const [newsRows,productRows,competitionRows]=await Promise.all([nr.ok?nr.json():[],pr.ok?pr.json():[],cr.ok?cr.json():[]]);
    const results=[];
    newsRows.forEach(x=>{const score=searchTextScore(x,q,['title','content','category']);if(score)results.push({score,type:'news',label:x.category||'最新消息',title:x.title,text:x.content,meta:x.date||'',url:x.link_url||('news.html')});});
    productRows.forEach(x=>{const score=searchTextScore(x,q,['name','description','category']);if(score)results.push({score,type:'product',label:x.category||'商品',title:x.name,text:x.description,meta:x.price!=null?'NT$ '+Number(x.price).toLocaleString():'',url:'products.html'});});
    competitionRows.forEach(x=>{const score=searchTextScore(x,q,['name','description','category']);if(score)results.push({score,type:'competition',label:x.category||'活動／比賽',title:x.name,text:x.description,meta:x.event_date||'日期未設定',url:'competitions.html?id='+encodeURIComponent(x.id)});});
    results.sort((a,b)=>b.score-a.score||a.title.localeCompare(b.title,'zh-Hant'));
    if(count)count.textContent='找到 '+results.length+' 筆結果';
    box.innerHTML=results.length?results.map(searchResultCard).join(''):'<div class="empty">找不到「'+esc(q)+'」相關內容。<br><small>可以試試商品名稱、活動名稱、公告關鍵字或分類。</small></div>';
  }catch(e){console.error('全站搜尋失敗:',e);box.innerHTML='<div class="empty">目前無法完成搜尋，請稍後再試。</div>';}
}
function initSiteSearch(){
  const form=$('siteSearchForm'), input=$('siteSearchInput');
  if(!form||!input)return;
  const params=new URLSearchParams(location.search); if(params.get('q'))input.value=params.get('q');
  form.addEventListener('submit',e=>{e.preventDefault();const q=input.value.trim();if(q)history.replaceState(null,'','search.html?q='+encodeURIComponent(q));runSiteSearch();});
  if(input.value.trim())runSiteSearch();
}

function initMyAppSettings(){
  const nav=$('myAppSettingsNav'), panel=$('myAppSettingsPanel');
  if(!nav||!panel)return;
  if(!window.AndroidApp||typeof AndroidApp.getVersionName!=='function')return;
  nav.classList.remove('hidden');
  const version=$('myAppInstalledVersion');
  if(version){try{version.textContent='目前安裝版本：'+AndroidApp.getVersionName()}catch(_){version.textContent='無法讀取版本資訊'}}
  const status=$('myPushRegistrationStatus');
  if(status){
    try { const saved=JSON.parse(localStorage.getItem('push_registration_status')||'null'); if(saved?.message) { status.textContent=saved.message; status.dataset.state=saved.state||'info'; } }
    catch(_){}
    if(!status.textContent.trim()) setPushRegistrationStatus('尚未確認推播裝置註冊狀態。', 'info');
  }
  const retry=$('retryPushRegistration');
  if(retry && !retry.dataset.bound){retry.dataset.bound='1';retry.addEventListener('click',()=>requestNativePushToken());}
}
function showMySection(id){const target=$(id);if(!target||!target.classList.contains('myPanel'))return;document.querySelectorAll('.myPanel').forEach(x=>x.classList.add('hidden'));target.classList.remove('hidden');document.querySelectorAll('.mySubnav a').forEach(a=>a.classList.toggle('active',a.dataset.target===id));if(id==='myOverviewPanel')loadMyOverview();if(id==='myOrdersPanel')loadMyOrders();if(id==='myGrowthPanel')loadMyGrowth();if(id==='myRewardsPanel')loadMyRewards();if(id==='myAppSettingsPanel')initMyAppSettings();}

const escD=s=>String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
async function loadDownloadFilesPublic(){const el=$('downloadList');if(!el)return;el.innerHTML='<div class="loading">正在載入…</div>';try{const r=await fetch(SUPABASE_URL+'/rest/v1/download_files?select=*&published=eq.true&order=created_at.desc',{headers:{apikey:SUPABASE_ANON_KEY}});const rows=r.ok?await r.json():[];el.innerHTML=rows.length?rows.map(x=>'<article class="notice"><div class="date">📦 '+escD(x.file_size?formatFileSizePublic(x.file_size):'檔案')+(x.version?' · v'+escD(x.version):'')+'</div><h3>📎 '+escD(x.title)+'</h3>'+(x.description?'<p>'+escD(x.description)+'</p>':'')+'<div class="competitionActions"><button class="btn" type="button" data-download-file="'+escD(x.id)+'">⬇️ 下載檔案</button></div></article>').join(''):'<div class="empty">目前沒有可下載的檔案。</div>';document.querySelectorAll('[data-download-file]').forEach(btn=>btn.onclick=async()=>{const id=btn.dataset.downloadFile;if(!visitorToken()){alert('請先登入會員。');return}btn.disabled=true;btn.textContent='⏳ 準備下載…';try{const row=rows.find(x=>String(x.id)===String(id));if(row?.storage_provider==='github'&&row?.file_url){await fetch(SUPABASE_URL+'/rest/v1/rpc/increment_download_count',{method:'POST',headers:{'Content-Type':'application/json',apikey:SUPABASE_ANON_KEY,Authorization:'Bearer '+visitorToken()},body:JSON.stringify({p_file_id:id})}).catch(()=>{});window.location.href=row.file_url;return}const t=visitorToken();const rr=await fetch(SUPABASE_URL+'/functions/v1/r2-downloads',{method:'POST',headers:{'Content-Type':'application/json',apikey:SUPABASE_ANON_KEY,Authorization:'Bearer '+t},body:JSON.stringify({action:'download-url',id})});const d=await rr.json().catch(()=>({}));if(!rr.ok||!d.url)throw new Error(d.error||'無法取得下載連結。');window.location.href=d.url;btn.textContent='⬇️ 下載檔案'}catch(e){alert(e.message);btn.textContent='⬇️ 下載檔案';btn.disabled=false}})}catch(e){el.innerHTML='<div class="empty">載入失敗，請稍後再試。</div>'}}
function formatFileSizePublic(n){const v=Number(n||0);if(!v)return '';const units=['B','KB','MB','GB','TB'];let i=0,x=v;while(x>=1024&&i<units.length-1){x/=1024;i++;}return x.toFixed(i?1:0)+' '+units[i]}
window.addEventListener('DOMContentLoaded',async()=>{bindMobileNav();initSiteSearch();if($('visitorLoginButton'))$('visitorLoginButton').onclick=visitorLogin;if($('visitorLogout'))$('visitorLogout').onclick=visitorLogout;const sessionOk=await ensureVisitorSession();if(sessionOk){$('visitorGate')?.classList.add('hidden');$('visitorLogout')?.classList.remove('hidden');requestNativePushToken()}else if($('visitorGate'))$('visitorGate').classList.remove('hidden');if($('sendTicket'))$('sendTicket').onclick=sendTicket;loadSite();if($('myCoupons')&&sessionOk)loadMyCoupons();loadQuickLinks();loadCompetitionMenu();loadNotificationBadge();loadDownloadFilesPublic();if($('competitionList')){loadCompetitionPage();loadActivityLeaderboard();}if($('myProfile')&&sessionOk){initMyAppSettings();loadMyProfile();loadMyCompetitions();loadMyAwards();loadMyNotifications();loadMyOrders();$('saveMyProfile')?.addEventListener('click',saveMyProfile);$('changeMyPassword')?.addEventListener('click',changeMyPassword);$('markAllNotifications')?.addEventListener('click',markAllNotificationsRead);$('deleteReadNotifications')?.addEventListener('click',deleteReadNotifications);$('notificationFilter')?.addEventListener('change',renderMyNotifications);showMySection(location.hash?location.hash.slice(1):'myProfilePanel');document.querySelectorAll('.mySubnav a').forEach(a=>a.addEventListener('click',e=>{e.preventDefault();const target=a.dataset.target;history.replaceState(null,'','#'+target);showMySection(target);}));} });
window.addEventListener('hashchange',()=>{const id=location.hash.slice(1);if(id&&$(id))showMySection(id);});