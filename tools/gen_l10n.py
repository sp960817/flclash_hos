#!/usr/bin/env python3
"""Generate ArkTS localization tables from FlClash v0.9.7 lib/l10n/l10n_*.dart.

Usage: python3 tools/gen_l10n.py <flclash_checkout> <out_dir>

Outputs:
  <out_dir>/services/l10n/<LOC>_<n>.ets   data chunks (arrays of "key\x01template")
  <out_dir>/services/l10n/Keys.ets        typed key constants (class K)

Template syntax understood by services/Strings.ets:
  {0} {1} ...          positional argument
  {{  }}  \\|            literal { } |
  {?N|one=...|other=...}  plural select on argument N (categories: zero one two few many other)
"""
import json
import os
import re
import sys

LOCALES = ['en', 'es', 'fr', 'ja', 'ko', 'ru', 'zh']
CHUNK = 400


def parse_params(text):
    names = []
    text = text.strip()
    if not text:
        return names
    for part in text.split(','):
        toks = part.strip().split()
        if len(toks) < 2:
            raise ValueError('bad param: ' + part)
        names.append(toks[-1])
    return names


class Scanner:
    def __init__(self, s, pos=0):
        self.s = s
        self.pos = pos

    def ws(self):
        while self.pos < len(self.s) and self.s[self.pos] in ' \t\r\n':
            self.pos += 1

    def peek(self):
        return self.s[self.pos] if self.pos < len(self.s) else ''

    def expect(self, ch):
        if not self.s.startswith(ch, self.pos):
            raise ValueError('expected %r at %d: %r' % (ch, self.pos, self.s[self.pos:self.pos + 40]))
        self.pos += len(ch)

    def read_string_pieces(self, until):
        """Reads one or more adjacent Dart string literals, returns list of
        ('lit', text) / ('arg', name). Stops (without consuming) at `until`."""
        pieces = []
        while True:
            self.ws()
            if self.peek() == "'":
                pieces.extend(self.read_literal())
            else:
                break
        if not pieces:
            raise ValueError('no string literal at %d: %r' % (self.pos, self.s[self.pos:self.pos + 60]))
        return pieces

    def read_literal(self):
        out = []
        assert self.peek() == "'"
        self.pos += 1
        lit = []
        while True:
            c = self.s[self.pos]
            if c == "'":
                self.pos += 1
                break
            if c == '\\':
                n = self.s[self.pos + 1]
                if n == 'n':
                    lit.append('\n')
                elif n == 't':
                    lit.append('\t')
                elif n == 'r':
                    lit.append('\r')
                elif n == "'":
                    lit.append("'")
                elif n == '"':
                    lit.append('"')
                elif n == '\\':
                    lit.append('\\')
                elif n == '$':
                    lit.append('$')
                elif n == 'u':
                    m = re.match(r'\{([0-9a-fA-F]+)\}|([0-9a-fA-F]{4})', self.s[self.pos + 2:])
                    if not m:
                        raise ValueError('bad \\u escape')
                    code = m.group(1) or m.group(2)
                    lit.append(chr(int(code, 16)))
                    self.pos += 2 + len(m.group(0))
                    continue
                else:
                    raise ValueError('unknown escape \\' + n)
                self.pos += 2
                continue
            if c == '$':
                if lit:
                    out.append(('lit', ''.join(lit)))
                    lit = []
                if self.s[self.pos + 1] == '{':
                    end = self.s.index('}', self.pos)
                    inner = self.s[self.pos + 2:end].strip()
                    self.pos = end + 1
                    if not re.fullmatch(r'[A-Za-z_][A-Za-z0-9_]*', inner):
                        raise ValueError('complex interpolation: ' + inner)
                    out.append(('arg', inner))
                else:
                    m = re.match(r'[A-Za-z_][A-Za-z0-9_]*', self.s[self.pos + 1:])
                    if not m:
                        raise ValueError('bad $ interpolation at %d' % self.pos)
                    out.append(('arg', m.group(0)))
                    self.pos += 1 + len(m.group(0))
                continue
            lit.append(c)
            self.pos += 1
        if lit:
            out.append(('lit', ''.join(lit)))
        return out

    def read_plural_logic(self):
        """self.pos at 'intl.Intl.pluralLogic('. Returns (count_expr, {cat: pieces})."""
        self.expect('intl.Intl.pluralLogic(')
        # count expr up to comma at depth 0
        depth = 0
        start = self.pos
        while True:
            c = self.s[self.pos]
            if c == '(':
                depth += 1
            elif c == ')':
                if depth == 0:
                    break
                depth -= 1
            elif c == ',' and depth == 0:
                break
            self.pos += 1
        count_expr = self.s[start:self.pos].strip()
        self.expect(',')
        cats = {}
        while True:
            self.ws()
            if self.peek() == ')':
                self.pos += 1
                break
            m = re.match(r'([A-Za-z_]\w*)\s*:\s*', self.s[self.pos:])
            if not m:
                raise ValueError('bad plural arg at %d' % self.pos)
            key = m.group(1)
            self.pos += len(m.group(0))
            if key == 'locale':
                self.ws()
                self.expect('localeName')
            else:
                cats[key] = self.read_string_pieces(',)')
            self.ws()
            if self.peek() == ',':
                self.pos += 1
        return count_expr, cats


def esc_lit(text):
    return text.replace('\\', '\\\\').replace('{', '{{').replace('}', '}}').replace('|', '\\|')


def to_template(pieces, params):
    out = []
    for kind, val in pieces:
        if kind == 'lit':
            out.append(esc_lit(val))
        else:
            if val not in params:
                raise ValueError('unknown interpolation $%s (params %r)' % (val, params))
            out.append('{%d}' % params.index(val))
    return ''.join(out)


def parse_getter(expr_src, params):
    sc = Scanner(expr_src)
    pieces = sc.read_string_pieces(';')
    return to_template(pieces, params)


def parse_method(params_src, body_src):
    params = parse_params(params_src)
    body = body_src.strip()
    if 'pluralLogic' in body:
        m = re.match(r'String _temp0 = ', body)
        if not m:
            raise ValueError('unexpected plural body: ' + body[:80])
        sc = Scanner(body, m.end())
        count_expr, cats = sc.read_plural_logic()
        sc.ws()
        sc.expect(';')
        sc.ws()
        # return EXPR;
        if not body.startswith('return ', sc.pos):
            raise ValueError('expected return: ' + body[sc.pos:sc.pos + 40])
        sc.pos += len('return ')
        ret_pieces = sc.read_string_pieces(';')
        # build plural token
        count_param = count_expr.strip()
        if count_param not in params:
            raise ValueError('plural count not a param: ' + count_param)
        order = ['zero', 'one', 'two', 'few', 'many', 'other']
        parts = []
        for cat in order:
            if cat in cats:
                parts.append(cat + '=' + to_template(cats[cat], params))
        if 'other' not in cats:
            raise ValueError('plural without other: ' + body[:80])
        plural_token = '{?%d|%s}' % (params.index(count_param), '|'.join(parts))
        out = []
        for kind, val in ret_pieces:
            if kind == 'lit':
                out.append(esc_lit(val))
            elif val == '_temp0':
                out.append(plural_token)
            elif val in params:
                out.append('{%d}' % params.index(val))
            else:
                raise ValueError('unknown interpolation $%s' % val)
        return ''.join(out)
    else:
        m = re.match(r'return ', body)
        if not m:
            raise ValueError('unexpected method body: ' + body[:80])
        sc = Scanner(body, m.end())
        pieces = sc.read_string_pieces(';')
        return to_template(pieces, params)


def parse_locale(path):
    src = open(path, encoding='utf-8').read()
    # isolate class body
    ci = src.index('extends AppLocalizations {')
    body_start = src.index('{', ci) + 1
    body_end = src.rindex('}')  # class close (file ends with it)
    body = src[body_start:body_end]
    starts = [m.start() for m in re.finditer(r'^  @override\n', body, re.M)]
    entries = []  # (key, template)
    for i, s in enumerate(starts):
        e = starts[i + 1] if i + 1 < len(starts) else len(body)
        block = body[s:e].strip('\n')
        m = re.match(r"  @override\n  String get (\w+) =>\n?(.*);\s*$", block, re.S)
        if m:
            key = m.group(1)
            tpl = parse_getter(m.group(2), [])
            entries.append((key, tpl))
            continue
        m = re.match(r"  @override\n  String (\w+)\((.*?)\) \{\n(.*)\n  \}\s*$", block, re.S)
        if m:
            key = m.group(1)
            tpl = parse_method(m.group(2), m.group(3))
            entries.append((key, tpl))
            continue
        raise ValueError('unparsed block in %s:\n%s' % (path, block[:200]))
    return entries


# HarmonyOS-only strings. Keep all keys in the generated tables and K.
MANUAL_BUNDLE_HINT = {
    'en': 'This system restricts the installed-app list. Enter bundle names below, separated by commas or new lines.',
    'es': 'Este sistema restringe la lista de apps instaladas. Escribe los nombres de paquete abajo, separados por comas o saltos de línea.',
    'fr': 'Ce système restreint la liste des apps installées. Saisissez les noms de package ci-dessous, séparés par des virgules ou des retours à la ligne.',
    'ja': 'このシステムではインストール済みアプリの一覧が制限されています。下にバンドル名をカンマまたは改行で区切って入力してください。',
    'ko': '이 시스템은 설치된 앱 목록을 제한합니다. 아래에 번들 이름을 쉼표 또는 줄바꿈으로 구분해 입력하세요.',
    'ru': 'Эта система ограничивает список установленных приложений. Введите имена пакетов ниже через запятую или с новой строки.',
    'zh': '当前系统限制了已安装应用列表的读取。请在下方输入包名，用逗号或换行分隔。',
}

# Each tuple follows LOCALES (en, es, fr, ja, ko, ru, zh).
HARMONY = {
    'vpnBackground': (
        'VPN and background activity',
        'VPN y actividad en segundo plano',
        'VPN et activité en arrière-plan',
        'VPN とバックグラウンド動作',
        'VPN 및 백그라운드 활동',
        'VPN и фоновая работа',
        'VPN 与后台运行',
    ),
    'keepAliveTitle': (
        'Location-assisted keepalive',
        'Mantener la actividad con la ubicación',
        'Maintien en activité par localisation',
        '位置情報による動作維持',
        '위치 기반 실행 유지',
        'Поддержание работы через геолокацию',
        '定位辅助保活',
    ),
    'keepAliveHint': (
        'While connected, request low-power approximate location about every 2 hours. Coordinates are discarded. May increase battery use.',
        'Con la VPN activa, se solicita la ubicación aproximada en modo de bajo consumo cada 2 h. No se guarda ni se envía. Puede aumentar el consumo.',
        'Lorsque le VPN est connecté, la position approximative est demandée en mode économique toutes les 2 h environ. Elle n’est ni enregistrée ni envoyée. La consommation peut augmenter.',
        'VPN 接続中、約 2 時間ごとに省電力モードでおおよその位置を要求します。座標は保存・送信しません。電池消費が増える場合があります。',
        'VPN 연결 중 약 2시간마다 저전력 모드로 대략적인 위치를 요청합니다. 좌표를 저장하거나 전송하지 않습니다. 배터리 사용량이 늘 수 있습니다.',
        'При подключённом VPN примерное местоположение запрашивается в экономном режиме раз в 2 часа. Координаты не сохраняются и не передаются. Расход батареи может возрасти.',
        '仅在 VPN 连接时请求低功耗模糊定位，间隔约 2 小时。不保存或上传坐标，可能增加耗电。',
    ),
    'keepAliveRunning': (
        'Location task active',
        'Tarea de ubicación activa',
        'Tâche de localisation active',
        '位置情報タスク実行中',
        '위치 작업 실행 중',
        'Задача геолокации активна',
        '定位任务运行中',
    ),
    'keepAlivePermission': (
        'Allow approximate location in app settings.',
        'Permite la ubicación aproximada en los ajustes de la app.',
        'Autorisez la position approximative dans les réglages de l’app.',
        'アプリの設定でおおよその位置情報を許可してください。',
        '앱 설정에서 대략적인 위치를 허용하세요.',
        'Разрешите доступ к примерному местоположению в настройках приложения.',
        '请在应用权限中允许模糊定位。',
    ),
    'keepAliveLocation': (
        'Turn on system location services.',
        'Activa la ubicación del sistema.',
        'Activez la localisation du système.',
        'システムの位置情報をオンにしてください。',
        '시스템 위치 서비스를 켜세요.',
        'Включите геолокацию в системе.',
        '请开启系统位置信息。',
    ),
    'keepAliveCancelled': (
        'Task cancelled. Your preference is saved.',
        'Tarea cancelada. Se conserva tu elección.',
        'Tâche annulée. Votre choix est conservé.',
        'タスクが取り消されました。設定は維持されます。',
        '작업이 취소되었습니다. 설정은 유지됩니다.',
        'Задача отменена. Выбор сохранён.',
        '任务已取消，保留开关选择。',
    ),
    'keepAliveFailed': (
        'Task request failed. Check permissions and return to the app.',
        'Error al iniciar la tarea. Comprueba los permisos y vuelve a la app.',
        'Échec du démarrage. Vérifiez les autorisations et revenez dans l’app.',
        '開始できませんでした。権限を確認してアプリに戻ってください。',
        '작업을 시작하지 못했습니다. 권한을 확인하고 앱으로 돌아오세요.',
        'Не удалось запустить задачу. Проверьте разрешения и вернитесь в приложение.',
        '任务申请失败，请检查权限后回到应用。',
    ),
    'keepAliveTimeout': (
        'Task request timed out.',
        'Se agotó el tiempo de espera.',
        'Délai de demande dépassé.',
        'タスク要求がタイムアウトしました。',
        '작업 요청 시간이 초과되었습니다.',
        'Истекло время ожидания задачи.',
        '任务申请超时。',
    ),
    'keepAliveWaiting': (
        'Waiting for the VPN tunnel',
        'Esperando el túnel VPN',
        'En attente du tunnel VPN',
        'VPN トンネルの準備待ち',
        'VPN 터널 대기 중',
        'Ожидание туннеля VPN',
        '等待 VPN 隧道就绪',
    ),
    'keepAlivePending': (
        'Requesting access or starting the task…',
        'Solicitando permisos o iniciando la tarea…',
        'Demande d’autorisation ou démarrage…',
        '権限を要求中、またはタスクを開始中…',
        '권한 요청 또는 작업 시작 중…',
        'Запрос разрешения или запуск задачи…',
        '正在申请权限或启动任务…',
    ),
    'keepAliveGrace': (
        'Control link lost. Holding task for up to 30 s.',
        'Control desconectado. Se mantiene la tarea hasta 30 s.',
        'Lien de contrôle perdu. Tâche maintenue 30 s au maximum.',
        '制御接続が切れました。最大 30 秒間タスクを維持します。',
        '제어 연결이 끊어졌습니다. 최대 30초간 작업을 유지합니다.',
        'Связь с ядром потеряна. Задача сохраняется до 30 с.',
        '控制连接中断，最多保留任务 30 秒。',
    ),
    'keepAliveForeground': (
        'Return to the app to start the task.',
        'Vuelve a la app para iniciar la tarea.',
        'Revenez dans l’app pour démarrer la tâche.',
        'アプリに戻るとタスクを開始できます。',
        '앱으로 돌아오면 작업을 시작할 수 있습니다.',
        'Для запуска задачи вернитесь в приложение.',
        '回到应用前台后可申请任务。',
    ),
    'keepRetry': (
        'Retry in {0} s',
        'Reintento en {0} s',
        'Nouvel essai dans {0} s',
        '{0} 秒後に再試行',
        '{0}초 후 재시도',
        'Повтор через {0} с',
        '{0} 秒后重试',
    ),
    'vpnApprox': (
        'Approximate location',
        'Ubicación aproximada',
        'Position approximative',
        'おおよその位置情報',
        '대략적인 위치',
        'Примерное местоположение',
        '模糊定位权限',
    ),
    'vpnLocation': (
        'Location services',
        'Servicios de ubicación',
        'Services de localisation',
        '位置情報サービス',
        '위치 서비스',
        'Геолокация',
        '系统位置信息',
    ),
    'vpnAllowed': (
        'Allowed',
        'Permitido',
        'Autorisé',
        '許可済み',
        '허용됨',
        'Разрешено',
        '已允许',
    ),
    'vpnDenied': (
        'Not granted',
        'Sin permiso',
        'Non autorisé',
        '未許可',
        '허용 안 됨',
        'Нет разрешения',
        '未授权',
    ),
    'vpnBattery': (
        'Battery and background activity',
        'Batería y actividad en segundo plano',
        'Batterie et activité en arrière-plan',
        'バッテリーとバックグラウンド動作',
        '배터리 및 백그라운드 활동',
        'Батарея и фоновая работа',
        '电池与后台活动',
    ),
    'vpnPowerHint': (
        'Power saving, ultra power saving and disconnecting during sleep can interrupt VPN. In Battery, check app launch and allow background activity. Keep the network connected during sleep.',
        'Los modos de ahorro y el corte de red en reposo pueden interrumpir la VPN. En Batería o Inicio de aplicaciones, permite la actividad en segundo plano y mantén la conexión en reposo.',
        'Les modes d’économie d’énergie et la coupure du réseau en veille peuvent interrompre le VPN. Dans Batterie ou Lancement des applications, autorisez l’activité en arrière-plan et maintenez la connexion en veille.',
        '省電力・超省電力モードやスリープ中のネットワーク切断により VPN が中断する場合があります。バッテリーまたはアプリ起動管理でバックグラウンド動作を許可し、スリープ中も接続を維持してください。',
        '절전 및 초절전 모드, 수면 중 네트워크 차단은 VPN을 중단시킬 수 있습니다. 배터리 또는 앱 시작 관리에서 백그라운드 활동을 허용하고 수면 중 연결을 유지하세요.',
        'Режимы экономии энергии и отключение сети во сне могут прервать VPN. В настройках батареи или запуска приложений разрешите фоновую работу и сохранение сети во сне.',
        '省电、超级省电或休眠断网可能中断 VPN。请在电池或应用启动管理中允许后台活动，并开启休眠时保持网络连接。',
    ),
    'vpnSettingsHelp': (
        'Open Settings manually. Check Battery, Location and FlClash permissions.',
        'Abre Ajustes y revisa Batería, Ubicación y los permisos de FlClash.',
        'Ouvrez les réglages et vérifiez Batterie, Localisation et les autorisations de FlClash.',
        'システム設定でバッテリー、位置情報、FlClash の権限を確認してください。',
        '설정에서 배터리, 위치 및 FlClash 권한을 확인하세요.',
        'Откройте настройки и проверьте батарею, геолокацию и разрешения FlClash.',
        '请手动打开系统设置，查看电池、位置信息和 FlClash 应用权限。',
    ),
    'vpnDiagnostics': (
        'VPN diagnostics',
        'Diagnóstico de VPN',
        'Diagnostic VPN',
        'VPN 動作診断',
        'VPN 실행 진단',
        'Диагностика VPN',
        'VPN 运行诊断',
    ),
    'vpnDiagHint': (
        'Newest first. # identifies a session. A new ID without a destroy event suggests an unexpected exit. Idle counters alone do not prove failure.',
        'Lo más reciente primero. # identifica la sesión. Un nuevo ID sin evento de cierre puede indicar una salida inesperada. Los contadores inactivos por sí solos no prueban un fallo.',
        'Événements récents en tête. # identifie la session. Un nouvel ID sans événement de fermeture peut signaler un arrêt inattendu. Des compteurs stables au repos ne prouvent pas une panne.',
        '新しい順です。# はセッションを示します。終了記録がなく ID が変わった場合は異常終了の可能性があります。通信がない時にカウンターが変化しなくても障害とは限りません。',
        '최신 기록부터 표시합니다. #은 세션을 나타냅니다. 종료 기록 없이 ID가 바뀌면 비정상 종료일 수 있습니다. 유휴 상태에서 수치가 그대로인 것만으로 장애를 판단할 수 없습니다.',
        'Сначала новые записи. # обозначает сеанс. Смена ID без записи о завершении может означать неожиданный выход. Неизменные счётчики при простое сами по себе не говорят о сбое.',
        '最新记录在前，# 表示会话。换号前没有销毁记录，可能是异常退出。空闲时计数不变不能证明断流。',
    ),
    'vpnEventsOnly': (
        'Hide routine samples',
        'Ocultar muestras periódicas',
        'Masquer les relevés périodiques',
        '定期サンプルを非表示',
        '정기 샘플 숨기기',
        'Скрыть плановые замеры',
        '隐藏例行采样',
    ),
    'vpnLive': (
        'Current tunnel',
        'Túnel actual',
        'Tunnel actuel',
        '現在のトンネル',
        '현재 터널',
        'Текущий туннель',
        '当前隧道',
    ),
    'vpnRefresh': (
        'Refresh records',
        'Actualizar registros',
        'Actualiser le journal',
        '記録を更新',
        '기록 새로고침',
        'Обновить журнал',
        '刷新记录',
    ),
    'vpnOlder': (
        'Older records',
        'Anteriores',
        'Plus anciens',
        '古い記録',
        '이전 기록',
        'Старые',
        '更早记录',
    ),
    'vpnNewer': (
        'Newer records',
        'Recientes',
        'Plus récents',
        '新しい記録',
        '최신 기록',
        'Новые',
        '较新记录',
    ),
    'diag_extCreate': (
        'Extension created',
        'Extensión creada',
        'Extension créée',
        '拡張機能を作成',
        '확장 생성',
        'Расширение создано',
        '扩展创建',
    ),
    'diag_extDestroy': (
        'Extension destroy requested',
        'Cierre de extensión solicitado',
        'Fermeture de l’extension demandée',
        '拡張機能の終了要求',
        '확장 종료 요청',
        'Запрошено завершение расширения',
        '扩展收到销毁回调',
    ),
    'diag_startFailed': (
        'Tunnel startup failed',
        'Error al iniciar el túnel',
        'Échec du démarrage du tunnel',
        'トンネルの開始に失敗',
        '터널 시작 실패',
        'Ошибка запуска туннеля',
        '隧道启动失败',
    ),
    'diag_tunReady': (
        'TUN started',
        'TUN iniciado',
        'TUN démarré',
        'TUN 開始',
        'TUN 시작',
        'TUN запущен',
        'TUN 启动成功',
    ),
    'diag_tunStop': (
        'TUN stopped',
        'TUN detenido',
        'TUN arrêté',
        'TUN 停止',
        'TUN 중지',
        'TUN остановлен',
        'TUN 已停止',
    ),
    'diag_stopFailed': (
        'TUN stop failed',
        'Error al detener TUN',
        'Échec de l’arrêt du TUN',
        'TUN の停止に失敗',
        'TUN 중지 실패',
        'Ошибка остановки TUN',
        'TUN 停止失败',
    ),
    'diag_tunSample': (
        'TUN RX {0} · dropped {1} · TX errors {2} · active TCP {3} · UDP replies {4}',
        'TUN RX {0} · descartados {1} · errores TX {2} · TCP activos {3} · respuestas UDP {4}',
        'TUN RX {0} · pertes {1} · erreurs TX {2} · TCP actifs {3} · réponses UDP {4}',
        'TUN 受信 {0} · 破棄 {1} · 送信エラー {2} · TCP 接続中 {3} · UDP 応答 {4}',
        'TUN 수신 {0} · 폐기 {1} · 송신 오류 {2} · 활성 TCP {3} · UDP 응답 {4}',
        'TUN принято {0} · сброшено {1} · ошибок TX {2} · активных TCP {3} · ответов UDP {4}',
        'TUN 收包 {0} · 丢包 {1} · 发送错误 {2} · 活跃 TCP {3} · UDP 回复 {4}',
    ),
    'diag_sampleFailed': (
        'TUN counters unavailable',
        'Contadores TUN no disponibles',
        'Compteurs TUN indisponibles',
        'TUN カウンターを取得できません',
        'TUN 수치 사용 불가',
        'Счётчики TUN недоступны',
        '未获取到 TUN 计数',
    ),
    'diag_protectTotal': (
        'Protect refusals {0}, including {1} timeouts',
        'Protecciones rechazadas {0}, incluidas {1} por tiempo agotado',
        'Refus de protection {0}, dont {1} délais dépassés',
        '保護拒否 {0} 回、うちタイムアウト {1} 回',
        '보호 거부 {0}회, 시간 초과 {1}회 포함',
        'Отказов защиты {0}, из них тайм-аутов {1}',
        '出口保护拒绝累计 {0} 次，其中超时 {1} 次',
    ),
    'diag_protectDenied': (
        'Socket protection failed',
        'Error de protección del socket',
        'Échec de la protection du socket',
        'ソケット保護に失敗',
        '소켓 보호 실패',
        'Ошибка защиты сокета',
        '套接字保护失败',
    ),
    'diag_processDenied': (
        'Process protection unavailable',
        'Protección del proceso no disponible',
        'Protection du processus indisponible',
        'プロセス保護を利用できません',
        '프로세스 보호 사용 불가',
        'Защита процесса недоступна',
        '进程保护不可用',
    ),
    'diag_netFailed': (
        'Network monitor failed. Retry in {0} ms',
        'Error de supervisión de red. Reintento en {0} ms',
        'Échec du suivi réseau. Nouvel essai dans {0} ms',
        'ネットワーク監視に失敗。{0} ミリ秒後に再試行',
        '네트워크 모니터링 실패. {0}ms 후 재시도',
        'Ошибка наблюдения за сетью. Повтор через {0} мс',
        '网络监听失败，{0} 毫秒后重试',
    ),
    'diag_netReady': (
        'Network monitor ready',
        'Supervisión de red activa',
        'Suivi réseau actif',
        'ネットワーク監視開始',
        '네트워크 모니터링 시작',
        'Наблюдение за сетью включено',
        '网络监听就绪',
    ),
    'diag_netOffline': (
        'Default network offline',
        'Red predeterminada sin conexión',
        'Réseau par défaut hors ligne',
        '既定のネットワークがオフライン',
        '기본 네트워크 오프라인',
        'Основная сеть недоступна',
        '默认网络离线',
    ),
    'diag_netUpdate': (
        'Network refreshed · link changed {0} · DNS changed {1}',
        'Red actualizada · cambio de enlace {0} · cambio de DNS {1}',
        'Réseau actualisé · changement de liaison {0} · changement DNS {1}',
        'ネットワーク更新 · 回線変更 {0} · DNS 変更 {1}',
        '네트워크 갱신 · 링크 변경 {0} · DNS 변경 {1}',
        'Сеть обновлена · смена канала {0} · смена DNS {1}',
        '网络已刷新 · 链路变化 {0} · DNS 变化 {1}',
    ),
    'diag_netRetry': (
        'Network refresh failed',
        'Error al actualizar la red',
        'Échec de l’actualisation réseau',
        'ネットワーク更新に失敗',
        '네트워크 갱신 실패',
        'Ошибка обновления сети',
        '网络刷新失败',
    ),
    'diag_wake': (
        'Accumulated sleep {0} s · refresh resolver',
        'Reposo acumulado {0} s · renovar conexiones DNS',
        'Veille cumulée {0} s · renouvellement des connexions DNS',
        '累積スリープ {0} 秒 · DNS 接続を更新',
        '누적 수면 {0}초 · DNS 연결 갱신',
        'Сон {0} с · обновление соединений DNS',
        '累计深睡 {0} 秒，刷新解析器连接',
    ),
    'diag_resolverFailed': (
        'Resolver refresh failed',
        'Error al renovar conexiones DNS',
        'Échec du renouvellement des connexions DNS',
        'DNS 接続更新に失敗',
        'DNS 연결 갱신 실패',
        'Ошибка обновления соединений DNS',
        '刷新解析器失败',
    ),
    'diag_ipcUp': (
        'Extension control connected',
        'Control de extensión conectado',
        'Contrôle de l’extension connecté',
        '拡張機能の制御接続を確立',
        '확장 제어 연결됨',
        'Канал управления расширением подключён',
        '扩展控制连接已建立',
    ),
    'diag_ipcDown': (
        'Extension control disconnected',
        'Control de extensión desconectado',
        'Contrôle de l’extension déconnecté',
        '拡張機能の制御接続が切断',
        '확장 제어 연결 끊김',
        'Канал управления расширением отключён',
        '扩展控制连接已断开',
    ),
    'diag_engineRunning': (
        'Engine running',
        'Motor en ejecución',
        'Moteur actif',
        'エンジン実行中',
        '엔진 실행 중',
        'Ядро работает',
        '引擎运行',
    ),
    'diag_engineIdle': (
        'Engine left running state',
        'Motor inactivo',
        'Moteur inactif',
        'エンジン停止中',
        '엔진 비활성',
        'Ядро неактивно',
        '引擎处于非运行状态',
    ),
    'diag_uiExit': (
        'UI started · previous UI exit reason {0}',
        'Interfaz iniciada · motivo de salida anterior {0}',
        'Interface démarrée · motif de la sortie précédente {0}',
        '画面を起動 · 前回の画面終了理由 {0}',
        'UI 시작 · 이전 UI 종료 사유 {0}',
        'Интерфейс запущен · причина прошлого выхода {0}',
        '界面启动 · 上次界面退出原因码 {0}',
    ),
    'diag_uiLost': (
        'UI disconnected from extension (reason {0})',
        'La interfaz se desconectó de la extensión (motivo {0})',
        'Interface déconnectée de l’extension (raison {0})',
        'UI と拡張機能の接続が切断（理由 {0}）',
        'UI와 확장의 연결 끊김 (원인 {0})',
        'Интерфейс отключён от расширения (причина {0})',
        '界面与扩展的控制连接断开（原因 {0}）',
    ),
    'diag_auditBlock': (
        'Tunnel audit blocked at stage {0} for {1}s',
        'Autocomprobación del túnel bloqueada en etapa {0} durante {1}s',
        'Audit du tunnel bloqué à l’étape {0} pendant {1} s',
        'トンネル監査が段階 {0} で {1} 秒間ブロック',
        '터널 점검이 단계 {0}에서 {1}초 동안 차단됨',
        'Проверка туннеля заблокирована на этапе {0} на {1} с',
        '隧道自检在阶段 {0} 阻塞（{1} 秒）',
    ),
    'diag_auditTimeout': (
        'Tunnel audit timed out at stage {0} after {1}s (count {2}); latch released',
        'Tiempo de espera agotado en la autocomprobación del túnel en etapa {0} tras {1}s (n.º {2}); bloqueo liberado',
        'Délai dépassé de l’audit du tunnel à l’étape {0} après {1} s (n° {2}) ; verrou libéré',
        'トンネル監査が段階 {0} でタイムアウト（{1} 秒・{2} 回目）、ロック解除',
        '터널 점검이 단계 {0}에서 시간 초과({1}초, {2}회), 잠금 해제됨',
        'Тайм-аут проверки туннеля на этапе {0} через {1} с (раз {2}); блокировка снята',
        '隧道自检在阶段 {0} 超时（{1} 秒，第 {2} 次），已强制释放',
    ),
    'diag_auditResume': (
        'Tunnel audit resumed after {0} timeouts (ok={1})',
        'Autocomprobación del túnel reanudada tras {0} tiempos de espera (ok={1})',
        'Audit du tunnel repris après {0} délais dépassés (ok={1})',
        'トンネル監査がタイムアウト {0} 回後に再開（正常={1}）',
        '터널 점검이 시간 초과 {0}회 후 재개됨(정상={1})',
        'Проверка туннеля возобновлена после {0} тайм-аутов (норма={1})',
        '隧道自检已恢复（此前超时 {0} 次，正常={1}）',
    ),
    'diag_ipcRebuild': (
        'Core control IPC client rebuilt (reason {0}, detail {1})',
        'Cliente IPC de control del núcleo reconstruido (motivo {0}, detalle {1})',
        'Client IPC de contrôle du noyau reconstruit (raison {0}, détail {1})',
        'コア制御 IPC クライアントを再構築（理由 {0}・詳細 {1}）',
        '코어 제어 IPC 클라이언트 재구성(원인 {0}, 상세 {1})',
        'Клиент управления IPC ядра пересоздан (причина {0}, детали {1})',
        '内核控制 IPC 客户端已重建（原因 {0}，详情 {1}）',
    ),
    'diag_coreRestart': (
        'VPN shutdown requested. Reconnect manually (reason {0}, failures {1})',
        'Se solicitó detener la VPN. Vuelve a conectar manualmente (motivo {0}, fallos {1})',
        'Arrêt du VPN demandé. Reconnectez-vous manuellement (motif {0}, échecs {1})',
        'VPN の停止を要求しました。手動で再接続してください（理由 {0}・連続失敗 {1}）',
        'VPN 중지를 요청했습니다. 수동으로 다시 연결하세요(원인 {0}, 연속 실패 {1})',
        'Запрошена остановка VPN. Подключитесь вручную (причина {0}, сбоев {1})',
        '已请求停止 VPN，请手动重新连接（原因 {0}，连续失败 {1} 次）',
    ),
    'diag_appExit': (
        'App process fault event (type {0}, pid {1}, reason {2})',
        'Evento de fallo de proceso de la app (tipo {0}, pid {1}, motivo {2})',
        'Événement de défaillance de processus (type {0}, pid {1}, cause {2})',
        'アプリプロセス異常イベント（種別 {0}・PID {1}・理由 {2}）',
        '앱 프로세스 이상 이벤트(유형 {0}, PID {1}, 사유 {2})',
        'Событие сбоя процесса приложения (тип {0}, pid {1}, причина {2})',
        '应用进程异常退出/卡死事件（类型 {0}，PID {1}，原因 {2}）',
    ),
    'diag_uiAttachFailed': (
        'UI could not reach the published session after {0} attempts',
        'La interfaz no contactó con la sesión tras {0} intentos',
        'Session inaccessible à l’interface après {0} tentatives',
        '画面から公開セッションへの接続に {0} 回失敗',
        'UI에서 게시된 세션에 {0}회 연결 실패',
        'Интерфейс не подключился к сеансу за {0} попыток',
        '界面尝试 {0} 次仍无法连接已发布的会话',
    ),
    'diag_uiDestroy': (
        'UI destroyed',
        'Interfaz cerrada',
        'Interface fermée',
        '画面を終了',
        'UI 종료',
        'Интерфейс закрыт',
        '界面销毁',
    ),
    'diag_keepRequest': (
        'Location task requested',
        'Tarea de ubicación solicitada',
        'Tâche de localisation demandée',
        '位置情報タスクを要求',
        '위치 작업 요청',
        'Запрошена задача геолокации',
        '申请定位任务',
    ),
    'diag_keepGranted': (
        'Location task granted',
        'Tarea de ubicación concedida',
        'Tâche de localisation accordée',
        '位置情報タスクを許可',
        '위치 작업 승인',
        'Задача геолокации разрешена',
        '定位任务申请成功',
    ),
    'diag_keepCancel': (
        'Location task cancelled · reason {0} · detail {1}',
        'Tarea cancelada · motivo {0} · detalle {1}',
        'Tâche annulée · motif {0} · détail {1}',
        '位置情報タスク取消 · 理由 {0} · 詳細 {1}',
        '위치 작업 취소 · 사유 {0} · 세부 코드 {1}',
        'Задача отменена · причина {0} · уточнение {1}',
        '定位任务取消 · 原因码 {0} · 细分码 {1}',
    ),
    'diag_keepError': (
        'Task failed · code {0}',
        'Error de tarea · código {0}',
        'Échec de la tâche · code {0}',
        'タスク失敗 · コード {0}',
        '작업 실패 · 코드 {0}',
        'Ошибка задачи · код {0}',
        '定位任务失败 · 错误码 {0}',
    ),
    'diag_keepPermission': (
        'Location permission unavailable',
        'Sin permiso de ubicación',
        'Autorisation de localisation indisponible',
        '位置情報の権限なし',
        '위치 권한 없음',
        'Нет доступа к геолокации',
        '定位权限不可用',
    ),
    'diag_keepLocation': (
        'Location services unavailable',
        'Ubicación no disponible',
        'Localisation indisponible',
        '位置情報サービスを利用できません',
        '위치 서비스 사용 불가',
        'Геолокация недоступна',
        '系统定位不可用',
    ),
    'diag_keepRelease': (
        'Task released',
        'Tarea liberada',
        'Tâche libérée',
        'タスクを解放',
        '작업 해제',
        'Задача завершена',
        '定位任务已释放',
    ),
    'diag_keepStopError': (
        'Task release not confirmed',
        'Cierre de tarea sin confirmar',
        'Arrêt de tâche non confirmé',
        'タスク終了を確認できません',
        '작업 종료 확인 불가',
        'Завершение задачи не подтверждено',
        '未确认定位任务释放成功',
    ),
    'diag_keepTimeout': (
        'Task request timeout',
        'Tiempo de solicitud agotado',
        'Délai de la demande dépassé',
        'タスク要求がタイムアウト',
        '작업 요청 시간 초과',
        'Тайм-аут запроса задачи',
        '定位任务申请超时',
    ),
    'diag_fdSample': (
        'FDs {0} · sockets {1} · stream {2} · dgram {3} · missed {4}',
        'FD {0} · sockets {1} · stream {2} · datagramas {3} · perdidos {4}',
        'FD {0} · sockets {1} · flux {2} · datagrammes {3} · manqués {4}',
        'FD {0} · ソケット {1} · ストリーム {2} · データグラム {3} · 欠落 {4}',
        'FD {0} · 소켓 {1} · 스트림 {2} · 데이터그램 {3} · 누락 {4}',
        'FD {0} · сокеты {1} · поток {2} · датаграммы {3} · пропущено {4}',
        'FD {0} · 套接字 {1} · 流 {2} · 数据报 {3} · 漏采 {4}',
    ),
    'diag_fdKinds': (
        'Socket kinds · TCP {0} · UDP {1} · Unix {2} · netlink {3} · other {4}',
        'Tipos de socket · TCP {0} · UDP {1} · Unix {2} · netlink {3} · otros {4}',
        'Types de socket · TCP {0} · UDP {1} · Unix {2} · netlink {3} · autres {4}',
        'ソケット種別 · TCP {0} · UDP {1} · Unix {2} · netlink {3} · その他 {4}',
        '소켓 종류 · TCP {0} · UDP {1} · Unix {2} · netlink {3} · 기타 {4}',
        'Типы сокетов · TCP {0} · UDP {1} · Unix {2} · netlink {3} · прочие {4}',
        '套接字类型 · TCP {0} · UDP {1} · Unix {2} · netlink {3} · 其它 {4}',
    ),
    'diag_fdTcp': (
        'TCP states · established {0} · close-wait {1} · fin-wait {2} · time-wait {3} · other {4}',
        'Estados TCP · establecido {0} · close-wait {1} · fin-wait {2} · time-wait {3} · otros {4}',
        'États TCP · établi {0} · close-wait {1} · fin-wait {2} · time-wait {3} · autres {4}',
        'TCP 状態 · 確立 {0} · close-wait {1} · fin-wait {2} · time-wait {3} · その他 {4}',
        'TCP 상태 · 연결됨 {0} · close-wait {1} · fin-wait {2} · time-wait {3} · 기타 {4}',
        'Состояния TCP · установлено {0} · close-wait {1} · fin-wait {2} · time-wait {3} · прочие {4}',
        'TCP 状态 · 已建立 {0} · close-wait {1} · fin-wait {2} · time-wait {3} · 其它 {4}',
    ),
}


def main():
    flclash = sys.argv[1]
    out_dir = sys.argv[2]
    l10n_dir = os.path.join(out_dir, 'services', 'l10n')
    os.makedirs(l10n_dir, exist_ok=True)

    tables = {}
    for loc in LOCALES:
        entries = parse_locale(os.path.join(flclash, 'lib', 'l10n', 'l10n_%s.dart' % loc))
        if set(HARMONY).intersection(k for k, _ in entries):
            raise SystemExit('HarmonyOS keys collide with upstream')
        entries.append(('manualBundleNameHint', MANUAL_BUNDLE_HINT[loc]))
        for key, translations in HARMONY.items():
            if len(translations) != len(LOCALES):
                raise SystemExit('missing translation for ' + key)
            value = translations[LOCALES.index(loc)]
            if sorted(re.findall(r'{\d+}', value)) != sorted(re.findall(r'{\d+}', translations[0])):
                raise SystemExit('invalid placeholders for ' + key)
            entries.append((key, value))
        tables[loc] = entries
        print('%-4s %d entries' % (loc, len(entries)))

    ref = [k for k, _ in tables['en']]
    for loc in LOCALES:
        keys = [k for k, _ in tables[loc]]
        if keys != ref:
            missing = set(ref) - set(keys)
            extra = set(keys) - set(ref)
            raise SystemExit('key mismatch in %s: missing=%r extra=%r' % (loc, sorted(missing)[:5], sorted(extra)[:5]))

    # sanity: no raw control chars other than \n \t in templates; no un-escaped '|'
    for loc, entries in tables.items():
        for k, tpl in entries:
            for ch in tpl:
                if ord(ch) < 0x20 and ch not in '\n\t':
                    raise SystemExit('control char in %s/%s' % (loc, k))
            # verify | outside plural tokens was escaped
            i = 0
            while i < len(tpl):
                c = tpl[i]
                if c == '\\':
                    i += 2
                    continue
                if c == '{' and tpl.startswith('{?', i):
                    # skip plural token
                    depth = 0
                    j = i
                    while j < len(tpl):
                        cj = tpl[j]
                        if cj == '\\':
                            j += 2
                            continue
                        if cj == '{':
                            depth += 1
                        elif cj == '}':
                            depth -= 1
                            if depth == 0:
                                break
                        elif cj == '|' and depth == 1:
                            pass
                        j += 1
                    i = j + 1
                    continue
                if c == '|':
                    raise SystemExit('unescaped pipe in %s/%s' % (loc, k))
                i += 1

    # emit data chunks
    manifest = []
    for loc in LOCALES:
        loc_u = loc.upper()
        entries = tables[loc]
        files = []
        for ci in range(0, len(entries), CHUNK):
            chunk = entries[ci:ci + CHUNK]
            name = '%s_%d' % (loc_u, ci // CHUNK)
            fname = name + '.ets'
            files.append(fname)
            lines = [
                '// AUTO-GENERATED by tools/gen_l10n.py from FlClash v0.9.7 lib/l10n/l10n_%s.dart' % loc,
                '// DO NOT EDIT. Each entry is "key\\x01template".',
                'export const %s: string[] = [' % name,
            ]
            for k, tpl in chunk:
                s = json.dumps(k + '\u0001' + tpl, ensure_ascii=False)
                lines.append(s + ',')
            lines.append('];')
            lines.append('')
            with open(os.path.join(l10n_dir, fname), 'w', encoding='utf-8') as f:
                f.write('\n'.join(lines))
        manifest.append((loc, loc_u, files))

    # emit Keys.ets
    all_keys = sorted(ref)
    reserved = {'name', 'arguments', 'caller', 'length', 'prototype', 'apply', 'bind', 'call',
                'toString', 'valueOf', 'constructor', 'hasOwnProperty', 'isPrototypeOf',
                'propertyIsEnumerable', 'toLocaleString'}
    klines = [
        '// AUTO-GENERATED by tools/gen_l10n.py — DO NOT EDIT.',
        '// Typed key constants for Strings.t(K.<key>). %d keys.' % len(all_keys),
        '// Keys colliding with Function built-ins get a "Key" suffix:',
        '// nameKey -> \'name\', argumentsKey -> \'arguments\', bindKey -> \'bind\'.',
        'export class K {',
    ]
    for k in all_keys:
        ident = k + 'Key' if k in reserved else k
        klines.append("  static readonly %s: string = '%s';" % (ident, k))
    klines.append('}')
    klines.append('')
    with open(os.path.join(l10n_dir, 'Keys.ets'), 'w', encoding='utf-8') as f:
        f.write('\n'.join(klines))

    # emit DataIndex.ets that concatenates chunks per locale
    ilines = ['// AUTO-GENERATED by tools/gen_l10n.py — DO NOT EDIT.',
              '// Concatenated per-locale tables ("key\\x01template" entries).']
    for loc, loc_u, files in manifest:
        for fname in files:
            ilines.append("import { %s } from './%s';" % (fname[:-4], fname[:-4]))
    ilines.append('')
    ilines.append('export class LocaleData {')
    for loc, loc_u, files in manifest:
        chain = '.concat('.join([f[:-4] for f in files]) + ')' * (len(files) - 1)
        ilines.append('  static %s(): string[] {' % loc_u)
        ilines.append('    return %s;' % chain)
        ilines.append('  }')
    ilines.append('}')
    ilines.append('')
    with open(os.path.join(l10n_dir, 'LocaleData.ets'), 'w', encoding='utf-8') as f:
        f.write('\n'.join(ilines))

    print('generated %d keys x %d locales in %s' % (len(ref), len(LOCALES), l10n_dir))


if __name__ == '__main__':
    main()
