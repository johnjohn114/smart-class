const { chromium } = require('playwright');
const assert = require('node:assert/strict');

const baseUrl = 'http://127.0.0.1:4173';
const competitionId = '2859a9c5-7a25-4b9e-a10b-42e03b24fbc4';
const memberId = 'preview-member-001';
const adminId = 'preview-admin-001';

const competition = {
  id: competitionId,
  name: '隔離測試：Minecraft 報名流程',
  category: 'Minecraft',
  event_date: '2099-12-12',
  description: '僅供瀏覽器自動化測試，不是真實賽事。',
  published: true,
  published_at: '2099-01-01T00:00:00Z',
  registration_deadline: '2099-12-01T15:59:00Z',
  registration_capacity: 3,
  registration_approval: true,
  registration_fields: ['Discord ID'],
  waitlist_enabled: true,
  checkin_enabled: false,
  completion_points: 0,
};

let registration;
let registrationPatchBodies = [];

function jsonResponse(body, status = 200) {
  return { status, contentType: 'application/json', body: JSON.stringify(body) };
}

async function installSupabaseMock(page) {
  await page.route('https://fsoowongtavlsrwvzbze.supabase.co/**', async route => {
    const request = route.request();
    const url = new URL(request.url());
    const path = url.pathname;
    const method = request.method();
    let body = [];

    if (path === '/auth/v1/token') {
      body = {
        access_token: 'preview-admin-token',
        refresh_token: 'preview-refresh-token',
        user: { id: adminId, email: 'admin-preview@example.invalid' },
      };
    } else if (path === '/auth/v1/user') {
      const token = request.headers().authorization || '';
      body = token.includes('preview-admin-token')
        ? { id: adminId, email: 'admin-preview@example.invalid' }
        : { id: memberId, email: 'member-preview@example.invalid' };
    } else if (path === '/rest/v1/profiles') {
      if (url.searchParams.get('role') === 'eq.admin' || url.searchParams.get('select') === 'role') {
        body = [{ id: adminId, role: 'admin' }];
      } else {
        body = [{ id: memberId, nickname: '測試會員', member_no: 999 }];
      }
    } else if (path === '/rest/v1/competitions') {
      body = [competition];
    } else if (path === '/rest/v1/competition_registrations') {
      if (method === 'GET') {
        const attendanceQuery = url.searchParams.get('status') === 'in.(active,approved)';
        if (attendanceQuery) body = [];
        else if (registration) body = [registration];
      } else if (method === 'POST') {
        const payload = request.postDataJSON();
        registration = {
          id: 'preview-registration-001',
          competition_id: competitionId,
          user_id: memberId,
          member_no: 999,
          nickname: payload.nickname,
          email: payload.email,
          note: payload.note,
          custom_fields: payload.custom_fields || {},
          status: 'pending',
          created_at: '2099-01-01T00:00:00Z',
          cancelled_at: null,
        };
        body = [registration];
      } else if (method === 'PATCH') {
        const patch = request.postDataJSON();
        registrationPatchBodies.push(patch);
        if (registration) registration = { ...registration, ...patch };
        body = request.headers().prefer?.includes('return=representation') ? [registration] : [];
      } else {
        body = { message: 'Method not allowed in isolated mock' };
        return route.fulfill(jsonResponse(body, 405));
      }
    } else if (path === '/rest/v1/competition_waitlist') {
      body = [];
    } else if (path === '/rest/v1/competition_attendance') {
      body = [];
    } else if (path === '/rest/v1/competition_results') {
      body = [];
    } else if (path === '/rest/v1/notifications') {
      body = [];
    } else if (method === 'HEAD') {
      return route.fulfill({ status: 200, headers: { 'content-range': '0-0/0' }, body: '' });
    } else {
      // All unrelated dashboard, leaderboard, and optional feature requests stay isolated.
      body = [];
    }

    return route.fulfill(jsonResponse(body));
  });
}

(async () => {
  const browser = await chromium.launch({ headless: true });
  try {
    // Member flow: the mock backend is the only API the page can reach.
    registration = null;
    registrationPatchBodies = [];
    const memberPage = await browser.newPage({ viewport: { width: 1440, height: 1000 } });
    await memberPage.addInitScript(() => localStorage.setItem('visitor_access_token', 'preview-member-token'));
    await installSupabaseMock(memberPage);
    await memberPage.goto(baseUrl + '/competitions.html?id=' + competitionId, { waitUntil: 'domcontentloaded' });

    const registrationBox = memberPage.locator('[data-registration-box="' + competitionId + '"]');
    await registrationBox.locator('[data-reg-submit]').waitFor();
    await registrationBox.locator('[data-reg-nickname]').fill('測試會員');
    await registrationBox.locator('[data-reg-note]').fill('第一次送出報名');
    await registrationBox.locator('[data-reg-field]').fill('preview-discord');
    await registrationBox.locator('[data-reg-submit]').click();
    await memberPage.getByText('已送出報名，等待管理員審核。').waitFor();
    assert.equal(registration.status, 'pending', 'approval-required event should be pending');
    assert.deepEqual(registration.custom_fields, { 'Discord ID': 'preview-discord' });

    await registrationBox.locator('[data-reg-edit]').click();
    await registrationBox.locator('[data-reg-note]').fill('修改既有報名資料');
    await registrationBox.getByText('💾 儲存修改').click();
    // Successful updates re-render the registration form, so the edit button is the completion signal.
    await registrationBox.locator('[data-reg-edit]').waitFor();
    assert.equal(registration.status, 'pending', 'editing must preserve pending status');
    assert.equal(registration.note, '修改既有報名資料');
    assert.ok(registrationPatchBodies.length >= 1);
    assert.ok(
      registrationPatchBodies.every(payload => !Object.hasOwn(payload, 'status')),
      'ordinary member edits must not send a status field',
    );

    // Admin flow: authenticate through a mocked auth endpoint and approve the same fixture row.
    const adminPage = await browser.newPage({ viewport: { width: 1440, height: 1000 } });
    await installSupabaseMock(adminPage);
    await adminPage.goto(baseUrl + '/admin.html', { waitUntil: 'domcontentloaded' });
    await adminPage.locator('#email').fill('admin-preview@example.invalid');
    await adminPage.locator('#password').fill('not-a-real-password');
    await adminPage.locator('#loginButton').click();
    await adminPage.locator('#dashboard').waitFor({ state: 'visible' });
    await adminPage.locator('[data-tab="competitionTab"]').click();
    await adminPage.locator('#adminCompetitions [data-cedit]').waitFor();
    await adminPage.locator('#adminCompetitions [data-cedit]').click();
    await adminPage.locator('#competitionRegistrations [data-reg-approve]').waitFor();

    adminPage.once('dialog', dialog => dialog.accept());
    await adminPage.locator('#competitionRegistrations [data-reg-approve]').click();
    await adminPage.locator('#competitionRegistrations div.date').filter({ hasText: '已通過' }).first().waitFor();
    assert.equal(registration.status, 'approved', 'admin approval should update the mocked registration');
    assert.equal(await adminPage.locator('#competitionRegistrations [data-reg-approve]').count(), 0);

    console.log('PASS: mocked member registration, pending-status edit preservation, and admin approval.');
    console.log('PASS: all Supabase auth and REST requests were intercepted; no production data was used.');
  } finally {
    await browser.close();
  }
})().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
