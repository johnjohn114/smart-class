(function () {
  'use strict';

  const $ = id => document.getElementById(id);
  const RPCS = {
    access: 'maintenance_test_access',
    list: 'maintenance_test_competitions_list',
    create: 'maintenance_test_competition_create',
    designate: 'maintenance_test_account_designate_confirmed',
    register: 'maintenance_test_register',
    waitlist: 'maintenance_test_join_waitlist',
    checkin: 'maintenance_test_checkin'
  };

  function sessionToken() {
    try {
      return localStorage.getItem('visitor_access_token') ||
        localStorage.getItem('access_token') || '';
    } catch (_) {
      return '';
    }
  }

  function setStatus(message, state) {
    const node = $('maintenanceTestStatus');
    node.textContent = message;
    node.dataset.state = state || 'info';
  }

  function apiConfig() {
    if (typeof SUPABASE_URL === 'undefined' || typeof SUPABASE_ANON_KEY === 'undefined' ||
        !SUPABASE_URL || !SUPABASE_ANON_KEY) {
      throw new Error('Supabase 設定尚未載入。');
    }
    return { url: String(SUPABASE_URL).replace(/\/$/, ''), key: SUPABASE_ANON_KEY };
  }

  async function rpc(name, args) {
    const config = apiConfig();
    const token = sessionToken();
    if (!token) throw new Error('請先從網站或管理後台登入，再開啟本測試專區。');
    const response = await fetch(config.url + '/rest/v1/rpc/' + name, {
      method: 'POST',
      headers: {
        apikey: config.key,
        Authorization: 'Bearer ' + token,
        'Content-Type': 'application/json',
        Accept: 'application/json'
      },
      body: JSON.stringify(args || {}),
      cache: 'no-store'
    });
    const payload = await response.json().catch(() => null);
    if (!response.ok) {
      const message = payload?.message || payload?.error_description || payload?.hint ||
        ('請求失敗（HTTP ' + response.status + '）。');
      throw new Error(message);
    }
    if (!payload || payload.ok !== true) {
      throw new Error(payload?.error?.message || '伺服器回應格式不正確。');
    }
    return payload.data || {};
  }

  function button(label, action, competitionId) {
    const node = document.createElement('button');
    node.type = 'button';
    node.className = 'btn secondary';
    node.textContent = label;
    node.addEventListener('click', async () => {
      node.disabled = true;
      try {
        await rpc(action, { p_competition_id: competitionId });
        setStatus(label + '成功。', 'success');
        await loadCompetitions();
      } catch (error) {
        setStatus(error.message || '操作失敗。', 'error');
      } finally {
        node.disabled = false;
      }
    });
    return node;
  }

  async function loadCompetitions() {
    const list = $('maintenanceTestCompetitions');
    list.replaceChildren();
    const data = await rpc(RPCS.list);
    const competitions = Array.isArray(data.competitions) ? data.competitions : [];
    if (!competitions.length) {
      const empty = document.createElement('p');
      empty.className = 'sub';
      empty.textContent = '目前沒有測試競賽，請管理員先建立一筆。';
      list.append(empty);
      return;
    }

    competitions.forEach(item => {
      const card = document.createElement('article');
      card.className = 'maintenanceTestItem';
      const info = document.createElement('div');
      const title = document.createElement('h3');
      const meta = document.createElement('p');
      title.textContent = item.title || '未命名測試競賽';
      meta.className = 'sub';
      meta.textContent = item.is_open ? '開放測試' : '已關閉';
      info.append(title, meta);
      card.append(info);

      if (window.MaintenanceTestRole === 'test_account' && item.is_open === true) {
        const actions = document.createElement('div');
        actions.className = 'maintenanceTestActions';
        actions.append(
          button('測試報名', RPCS.register, item.competition_id),
          button('加入候補', RPCS.waitlist, item.competition_id),
          button('測試簽到', RPCS.checkin, item.competition_id)
        );
        card.append(actions);
      }
      list.append(card);
    });
  }

  async function initialize() {
    try {
      const access = await rpc(RPCS.access);
      if (access.allowed !== true ||
          !['admin', 'test_account'].includes(access.role)) {
        setStatus('此帳號沒有維護測試專區的使用權限。', 'error');
        return;
      }

      window.MaintenanceTestRole = access.role;
      $('maintenanceTestCompetitionsPanel').classList.remove('maintenanceTestHidden');
      if (access.role === 'admin') {
        $('maintenanceTestAdmin').classList.remove('maintenanceTestHidden');
        setStatus('管理員權限已確認。你可以建立測試競賽並查看隔離測試資料。', 'success');
      } else {
        $('maintenanceTestMember').classList.remove('maintenanceTestHidden');
        setStatus('指定測試帳號已確認。你可以在維護期間使用隔離測試流程。', 'success');
      }
      await loadCompetitions();
    } catch (error) {
      setStatus(error.message || '無法確認測試權限；為安全起見，已停止載入測試功能。', 'error');
    }
  }

  $('maintenanceTestDesignate').addEventListener('click', async () => {
    const control = $('maintenanceTestDesignate');
    control.disabled = true;
    try {
      await rpc(RPCS.designate);
      setStatus('已指定既有測試訪客帳號。只有該帳號可進入測試會員流程。', 'success');
    } catch (error) {
      setStatus(error.message || '指定測試帳號失敗。', 'error');
    } finally {
      control.disabled = false;
    }
  });

  $('maintenanceTestCreate').addEventListener('click', async () => {
    const title = $('maintenanceTestTitle').value.trim();
    if (!title) {
      setStatus('請輸入測試競賽名稱。', 'error');
      return;
    }
    const control = $('maintenanceTestCreate');
    control.disabled = true;
    try {
      await rpc(RPCS.create, { p_title: title });
      $('maintenanceTestTitle').value = '';
      setStatus('測試競賽已建立。', 'success');
      await loadCompetitions();
    } catch (error) {
      setStatus(error.message || '建立測試競賽失敗。', 'error');
    } finally {
      control.disabled = false;
    }
  });

  $('maintenanceTestRefresh').addEventListener('click', () => {
    loadCompetitions().then(
      () => setStatus('測試競賽列表已更新。', 'success'),
      error => setStatus(error.message || '讀取測試競賽失敗。', 'error')
    );
  });

  initialize();
})();
