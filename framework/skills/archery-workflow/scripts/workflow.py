"""Archery 网页会话适配器，仅预检 SQL 和创建审核工单。需要 Python 3.8+。"""

import argparse
import getpass
import http.cookiejar
import json
import os
import sys
from datetime import datetime, timedelta
from html.parser import HTMLParser
from http.client import HTTPException
from pathlib import Path
from urllib.parse import urlencode, urlsplit
from urllib.request import HTTPRedirectHandler, HTTPCookieProcessor, Request, build_opener


SKILL_TITLE_PREFIX = '【archery-workflow-skill】'


def skill_title(title, environment=None, application_name=None):
    """组合来源、已确认的环境与应用名；无上下文时仅用于历史工单查回。"""
    title = title.strip()
    if not environment and not application_name:
        return title if title.startswith(SKILL_TITLE_PREFIX) else SKILL_TITLE_PREFIX + title
    if not environment or not application_name:
        raise ValueError('环境与应用名必须同时提供。')
    prefix = f'{SKILL_TITLE_PREFIX}【{environment}】{application_name} '
    if title.startswith(prefix):
        if not title[len(prefix):].strip():
            raise ValueError('完整工单标题必须包含业务变更说明。')
        return title
    if title.startswith(SKILL_TITLE_PREFIX):
        raise ValueError('标题中的环境或应用名与参数不符，请传业务说明或匹配的完整标题。')
    return prefix + title


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        # 登录过期或反代跳转时停止，避免把会话发往另一站点。
        return None


class WorkflowPage(HTMLParser):
    def __init__(self):
        super().__init__()
        self.groups = []
        self.sql = None
        self.receipt = {}
        self._headers = []
        self._cells = []
        self._text = None
        self._hidden_tag = None

    def handle_starttag(self, tag, attrs):
        option = dict(attrs)
        if tag == 'option' and 'group-id' in option:
            self.groups.append((option.get('value'), option['group-id']))
        elif tag == 'input' and option.get('id') == 'editSqlContent':
            self.sql = option.get('value')
        elif tag == 'table':
            self._headers = []
        elif tag == 'tr':
            self._cells = []
        elif tag in ('th', 'td'):
            self._text = []
        elif self._text is not None and 'hidden' in option:
            # 状态单元格还包含隐藏的内部枚举，回执只显示可见的审批状态。
            self._hidden_tag = tag

    def handle_data(self, data):
        if self._text is not None and self._hidden_tag is None:
            self._text.append(data)

    def handle_endtag(self, tag):
        if tag == self._hidden_tag:
            self._hidden_tag = None
        if tag in ('th', 'td') and self._text is not None:
            text = ''.join(self._text).strip()
            (self._headers if tag == 'th' else self._cells).append(text)
            self._text = None
        elif tag == 'tr' and self._cells and len(self._cells) == len(self._headers):
            if {'组', '目标实例', '数据库', '当前状态'}.issubset(self._headers):
                self.receipt = dict(zip(self._headers, self._cells))

    def matches_sql(self, expected):
        """平台会去掉文件末尾换行；保留语句内部的空白、注释和字面量。"""
        def normalize(text):
            return text.replace('\r\n', '\n').rstrip('\n')

        return self.sql is not None and normalize(self.sql) == normalize(expected)


class Archery:
    def __init__(self, origin):
        self.origin = origin
        self.cookies = http.cookiejar.CookieJar()
        self.http = build_opener(NoRedirect(), HTTPCookieProcessor(self.cookies))

    def request(self, path, *, form=None, payload=None, html=False):
        headers = {'Referer': self.origin + '/submitsql/'}
        body = None
        if form is not None or payload is not None:
            headers['X-CSRFToken'] = next((c.value for c in self.cookies if c.name == 'csrftoken'), '')
            headers['X-Requested-With'] = 'XMLHttpRequest'
            if form is not None:
                headers['Content-Type'] = 'application/x-www-form-urlencoded'
                body = urlencode(form, doseq=True).encode()
            else:
                headers['Content-Type'] = 'application/json'
                body = json.dumps(payload, ensure_ascii=False).encode()
        request = Request(self.origin + path, data=body, headers=headers)
        with self.http.open(request, timeout=30) as response:
            text = response.read().decode('utf-8-sig')
        return text if html else json.loads(text)

    def login(self):
        self.request('/login/', html=True)
        username = os.getenv('ARCHERY_USERNAME')
        password = os.getenv('ARCHERY_PASSWORD')
        if not username:
            raise ValueError('请通过用户环境设置 ARCHERY_USERNAME。')
        if not password:
            if not sys.stdin.isatty():
                raise ValueError('请由本机凭据工具为该进程提供 ARCHERY_PASSWORD，或从交互终端运行。')
            password = getpass.getpass('Archery 密码: ')
        result = self.request('/authenticate/', form={'username': username, 'password': password})
        if result.get('status') != 0 or result.get('data'):
            raise ValueError('Archery 登录未完成，请核对账号或使用平台要求的二次认证流程。')

    def target(self, group, instance, database):
        page = WorkflowPage()
        page.feed(self.request('/submitsql/', html=True))
        groups = [gid for name, gid in page.groups if name == group]
        if len(groups) != 1:
            raise ValueError('当前账号的提单页未匹配到唯一资源组。')
        result = self.request('/group/instances/', form={'group_name': group, 'tag_code': 'can_write'})
        instances = [item for item in visible_data(result) if item['instance_name'] == instance]
        if len(instances) != 1:
            raise ValueError('该资源组内未匹配到唯一可提单实例。')
        query = urlencode({'instance_name': instance, 'resource_type': 'database'})
        if database not in visible_data(self.request('/instance/instance_resource/?' + query)):
            raise ValueError('目标数据库未出现在该实例的可见库列表中。')
        return groups[0], instances[0]['id']

    def detail(self, workflow_id):
        page = WorkflowPage()
        page.feed(self.request(f'/detail/{workflow_id}/', html=True))
        page.close()
        return page

    def verify(self, workflow_id, args, sql):
        """已知工单号时直接核对详情；查回失败仍保留工单号供只读重试。"""
        link = f'{self.origin}/detail/{workflow_id}/'
        try:
            page = self.detail(workflow_id)
            info = page.receipt
            if not info.get('当前状态'):
                raise ValueError('缺少审批状态或目标信息')
            if (info['组'], info['目标实例'], info['数据库']) != (args.group, args.instance, args.database):
                raise ValueError('资源组、实例或数据库与提交目标不符')
            if not page.matches_sql(sql):
                raise ValueError('SQL 原文缺失或与提交文件不一致')
        except (OSError, HTTPException, ValueError) as error:
            raise ValueError(f'工单 #{workflow_id}  {link}  详情待核对（{error}）。可用 find --workflow-id {workflow_id} 只读复核。') from error
        print(f"工单 #{workflow_id}  {link}  {info['组']} / {info['目标实例']} / {info['数据库']}  SQL 已核对  {info['当前状态']}")

    def find(self, args, sql, group_id, instance_id):
        """在可见记录里对照目标及原文，只列出候选，保留同名重复提交。"""
        # 指定环境和应用时只匹配完整标题，避免混入其他环境同名工单。
        titles = ({skill_title(args.title, args.environment, args.application_name)}
                  if args.environment else {args.title, skill_title(args.title)})
        offset = 0
        while True:
            page = self.request('/sqlworkflow_list/', form={
                'search': args.title, 'group_id': group_id, 'instance_id': instance_id,
                'syntax_type[]': [0, 1, 2], 'limit': 100, 'offset': offset,
                'navStatus': '', 'start_date': '', 'end_date': '',
            })
            rows = page['rows']
            for row in rows:
                if row['workflow_name'] not in titles or (
                        row['group_name'], row['instance__instance_name'], row['db_name']) != (
                        args.group, args.instance, args.database):
                    continue
                path = f"/detail/{int(row['id'])}/"
                detail = self.detail(int(row['id']))
                if detail.sql is None:
                    raise ValueError('工单详情缺少 SQL 原文，请在平台核对。')
                if detail.matches_sql(sql):
                    yield f"{self.origin}{path}  {row['workflow_name']}  {row['create_time']}  {row['engineer_display']}  {row['status']}"
            offset += len(rows)
            if not rows or offset >= int(page['total']):
                break


def visible_data(response):
    if response.get('status') != 0 or not isinstance(response.get('data'), list):
        raise ValueError('Archery 没有返回资源列表，请核对账号权限与平台版本。')
    return response['data']


def run():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=['check', 'submit', 'find'])
    parser.add_argument('--sql', type=Path, required=True)
    for field in ('group', 'instance', 'database'):
        parser.add_argument('--' + field, required=True)
    parser.add_argument('--title', help='工单名称，创建时必填；提交自动添加技能来源标识，查回兼容原始名称')
    parser.add_argument('--environment', help='已确认的目标环境名称，如测试、预生产、生产；创建时必填')
    parser.add_argument('--application-name', help='目标项目 spring.application.name 的实际值；创建时必填')
    parser.add_argument('--workflow-id', type=int, help='find 直接核对指定工单号')
    parser.add_argument('--backup', choices=['yes', 'no'], help='按项目的备份选择，创建时必填')
    parser.add_argument('--demand-url', default='')
    parser.add_argument('--start', default='', help='平台当地时间 YYYY-MM-DD HH:MM')
    parser.add_argument('--end', default='')
    parser.add_argument('--accept-warnings', action='store_true', help='提交已审阅警告的 SQL')
    args = parser.parse_args()
    if args.workflow_id is not None and (args.action != 'find' or args.workflow_id <= 0):
        parser.error('--workflow-id 仅用于 find，须为正整数。')
    if args.action in ('submit', 'find') and args.workflow_id is None and not (args.title or '').strip():
        parser.error('创建或按名称查找工单需要 --title。')
    if args.action == 'submit' and args.backup is None:
        parser.error('submit 需要 --backup。')
    for field in ('environment', 'application_name'):
        value = getattr(args, field)
        if value is not None:
            value = value.strip()
            if not value or any(c in value for c in ('【', '】')) or any(c.isspace() for c in value):
                parser.error('环境与应用名必须非空，且不能含空白或标题括号。')
            setattr(args, field, value)
    if bool(args.environment) != bool(args.application_name):
        parser.error('--environment 与 --application-name 必须同时提供。')
    if args.action == 'submit' and not args.environment:
        parser.error('submit 需要 --environment 和 --application-name。')
    if args.title:
        args.title = args.title.strip()
    # 在登录与预检前确认完整标题，避免已填标题与目标上下文冲突。
    submit_title = None
    if args.action == 'submit':
        submit_title = skill_title(args.title, args.environment, args.application_name)
    if args.start or args.end:
        fmt = '%Y-%m-%d %H:%M'
        if datetime.strptime(args.end, fmt) - datetime.strptime(args.start, fmt) < timedelta(hours=1):
            parser.error('执行窗口至少 60 分钟。')
    sql = args.sql.read_bytes().decode('utf-8-sig')
    if args.sql.suffix.lower() != '.sql' or not sql.strip() or '不可直接执行' in sql:
        parser.error('请指定已核实的、非空的 UTF-8 .sql 文件。')

    # 目标站点来自用户环境，项目只能选择该站内的组、实例与库。
    origin = os.getenv('ARCHERY_URL', '').rstrip('/')
    url = urlsplit(origin)
    if url.scheme not in ('http', 'https') or not url.hostname or url.username is not None or url.path or url.query or url.fragment:
        parser.error('ARCHERY_URL 应为 Archery 站点地址，只包含协议、主机和可选端口。')
    if url.scheme == 'http' and os.getenv('ARCHERY_ALLOW_HTTP') != '1':
        parser.error('HTTP 会明文传输凭据与 SQL。使用 HTTPS，或为已确认的内网站点设置 ARCHERY_ALLOW_HTTP=1。')
    client = Archery(origin)
    client.login()
    if args.workflow_id is not None:
        client.verify(args.workflow_id, args, sql)
        return
    group_id, instance_id = client.target(args.group, args.instance, args.database)
    if args.action == 'find':
        matches = list(client.find(args, sql, group_id, instance_id))
        print('\n'.join(matches) if matches else '当前可见列表尚无完全匹配的工单。')
        return
    result = client.request('/api/v1/workflow/sqlcheck/', payload={
        'full_sql': sql, 'instance_id': instance_id, 'db_name': args.database,
    })
    counts = [result.get(k) for k in ('error_count', 'warning_count')]
    if not all(type(n) is int and n >= 0 for n in counts) or not result.get('rows'):
        raise ValueError('预检返回格式异常，请在 Archery 中核对。')
    print(f'预检 {args.group} / {args.instance} / {args.database}，错误 {counts[0]}，警告 {counts[1]}。', flush=True)
    if any(counts):
        for row in result['rows']:
            if str(row.get('errlevel')) in ('1', '2'):
                print(f"第 {row.get('id')} 项：{row.get('errormessage', '')}", file=sys.stderr)
        if counts[0] or not args.accept_warnings:
            raise ValueError('请处理预检结果后再自动提单。')
    if args.action == 'check':
        return

    title = submit_title
    print(f'提交工单标题：{title}', flush=True)
    workflow = {'workflow_name': title, 'group_id': group_id, 'instance': instance_id,
                'db_name': args.database, 'is_backup': args.backup == 'yes', 'demand_url': args.demand_url,
                'run_date_start': args.start, 'run_date_end': args.end, 'is_offline_export': 0}
    # POST 没有幂等键。即使响应丢失，服务端也可能已经创建了工单。
    try:
        reply = client.request('/api/v1/workflow/', payload={'workflow': workflow, 'sql_content': sql})
        workflow_id = str(reply.get('workflow_id', ''))
        if not workflow_id.isascii() or not workflow_id.isdigit() or int(workflow_id) <= 0:
            raise ValueError('响应缺少有效工单号')
    except (OSError, HTTPException, ValueError, AttributeError) as error:
        raise ValueError(f'创建结果待核对（{error}）。使用 find 按本次目标及 SQL 原文查回工单。') from error
    client.verify(workflow_id, args, sql)


if __name__ == '__main__':
    try:
        run()
    except (OSError, HTTPException, ValueError, KeyError, AttributeError) as exc:
        sys.exit(str(exc))
