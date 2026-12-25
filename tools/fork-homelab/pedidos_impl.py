"""pedidos_impl: andamento de cada pedido do Seerr para a ilha do Moonfin (rota GET /v1/pedidos do homelab-versoes).
Carregado por pedidos.py, que o recarrega sozinho quando este arquivo muda (sem reiniciar o servico).
So leitura. Fontes: /var/log/homelab-requests.csv (registro por pedido, a cada 5 min) e, ao vivo, o sqlite do
Seerr (pedido novo aparece na hora; titulo disponivel no Seerr vira pronto sem esperar o registro).
Resposta sem hash, release ou debrid: so etapa, horarios e textos prontos em portugues."""
import csv, json, os, sqlite3, sys, time, datetime
from zoneinfo import ZoneInfo

TZ = ZoneInfo('America/Sao_Paulo')

LEDGER = os.environ.get('PEDIDOS_CSV', '/var/log/homelab-requests.csv')
JANELA_PRONTO_H = 48   # pedidos prontos continuam aparecendo por 48 h (para o aviso e a fileira)
JANELA_ABERTO_D = 30   # pedidos abertos ha mais de 30 dias saem da lista
ETAPAS = ['pedido', 'busca', 'preparo', 'biblioteca', 'pronto']
TEXTO = {
    'pedido': ('Pedido recebido', 'O Seerr aprovou o pedido'),
    'busca': ('Procurando a melhor versão', 'Comparando versões no Real-Debrid e no TorBox'),
    'preparo': ('Preparando o arquivo', 'A versão escolhida está sendo preparada'),
    'biblioteca': ('Chegando na biblioteca', 'O Jellyfin está catalogando'),
    'pronto': ('Pronto para assistir', None),
    'em_breve': ('Em breve', 'Ainda não lançado. O preparo começa sozinho no lançamento.'),
    'atencao': ('Precisa de atenção', 'Nenhuma versão disponível por enquanto. Nova tentativa automática em breve.'),
}
SEERR_DB = os.environ.get('PEDIDOS_SEERR_DB', '/home/fernando/media-stack/overseerr-config/db/db.sqlite3')
_cache = {'mtime': 0, 'rows': []}
_donos = {'t': 0, 'map': {}}

def _norm(u): return (u or '').replace('-', '').lower()

def donos():
    """pedido do Seerr -> id do usuario do Jellyfin que pediu (so leitura, cache de 60 s)."""
    if time.time() - _donos['t'] < 60: return _donos['map']
    m = {}
    try:
        c = sqlite3.connect('file:%s?mode=ro' % SEERR_DB, uri=True, timeout=5)
        for rid, jf in c.execute('select r.id, u.jellyfinUserId from media_request r join user u on u.id = r.requestedById'):
            m[str(rid)] = _norm(jf)
        c.close()
    except Exception:
        m = _donos['map']
    _donos.update(t=time.time(), map=m)
    return m

_seerr = {'t': 0, 'rows': []}

def seerr_vivo():
    """Pedidos do Seerr com o estado da midia (so leitura, cache de 15 s)."""
    if time.time() - _seerr['t'] < 15: return _seerr['rows']
    rows = []
    try:
        c = sqlite3.connect('file:%s?mode=ro' % SEERR_DB, uri=True, timeout=5)
        q = ('select r.id, r.status, r.createdAt, m.tmdbId, m.mediaType, m.status, m.mediaAddedAt, m.updatedAt '
             'from media_request r join media m on m.id = r.mediaId')
        for rid, rst, cri, tmdb, tipo, mst, add, upd in c.execute(q):
            rows.append({'req_id': str(rid), 'req_status': rst, 'criado': _utc(cri), 'tmdb': str(tmdb),
                         'tipo': tipo, 'media_status': mst, 'atualizado': _utc(add) or _utc(upd)})
        c.close()
    except Exception:
        rows = _seerr['rows']
    _seerr.update(t=time.time(), rows=rows)
    return rows

def _utc(s):
    """data do Seerr (UTC) -> hora local sem fuso, como as do registro."""
    try:
        d = datetime.datetime.strptime((s or '')[:19], '%Y-%m-%d %H:%M:%S')
        return d.replace(tzinfo=datetime.timezone.utc).astimezone(TZ).replace(tzinfo=None)
    except ValueError:
        return None

def _t(s):
    s = (s or '').strip()
    if not s: return None
    try: return datetime.datetime.strptime(s[:16], '%Y-%m-%d %H:%M')
    except ValueError: return None

def _iso(d): return d.strftime('%Y-%m-%dT%H:%M:00-03:00') if d else None

def _rows():
    try: m = os.stat(LEDGER).st_mtime
    except OSError: return []
    if m != _cache['mtime']:
        with open(LEDGER, newline='', encoding='utf-8') as f: _cache['rows'] = list(csv.DictReader(f))
        _cache['mtime'] = m
    return _cache['rows']

def _etapa(r):
    est = (r.get('riven_estado') or '').strip()
    mot = (r.get('riven_motivo') or '').lower()
    if _t(r.get('jellyfin')): return 'pronto'
    if est == 'Unreleased': return 'em_breve'
    if est in ('Failed',) or 'giveup' in mot or 'desist' in mot: return 'atencao'
    if any(_t(r.get(k)) for k in ('downloaded', 'completed', 'symlink')): return 'biblioteca'
    if _t(r.get('scraped')): return 'preparo'
    if _t(r.get('indexed')) or _t(r.get('riven_pedido')): return 'busca'
    return 'pedido'

LB_DIR = os.environ.get('PEDIDOS_LB_DIR', '/home/fernando/letterboxd-sync')
# Os 143 primeiros itens da watchlist entraram no Seerr num lote so (importacao do Letterboxd), em ordem de tmdb:
# o createdAt deles nao diz nada. Depois do fim do lote, o createdAt e a hora real em que o item entrou.
FIM_LOTE = '2026-11-22 07:20:59'
_lista = {}

def _pediu_lista():
    """A rota so repassa usuario e todos. Enquanto /v1/minha-lista nao existe (precisa reiniciar o servico),
    ?minha_lista=1 e lido da query que o handler da rota guarda na variavel local q."""
    f = sys._getframe(1)
    for _ in range(6):
        if f is None: break
        q = f.f_locals.get('q')
        if isinstance(q, dict) and 'minha_lista' in q:
            return str(q.get('minha_lista')) == '1'
        f = f.f_back
    return False

def _lb_slugs(seerr_uid):
    """Slugs da watchlist do Letterboxd desse usuario do Seerr (indice 0 = mais recente) e slug -> tmdb."""
    try:
        cfg = json.load(open(os.path.join(LB_DIR, 'config.json')))
        lb = next((u.get('letterboxd') for u in cfg.get('users', []) if u.get('seerr_user_id') == seerr_uid), None)
        if not lb: return [], {}
        cur = json.load(open(os.path.join(LB_DIR, 'state', '%s.current.json' % lb)))
        cache = json.load(open(os.path.join(LB_DIR, 'state', 'tmdb_cache.json')))
        return list(cur.get('slugs') or []), cache
    except Exception:
        return [], {}

def minha_lista(usuario):
    """Minha lista (watchlist do Seerr) do dono do token, da mais nova para a mais antiga (cache de 60 s).
    Itens com createdAt real (depois do lote de 22/11) vem primeiro, por createdAt; os do lote seguem a ordem
    do Letterboxd. source = letterboxd se o titulo esta na watchlist do Letterboxd, senao moonfin."""
    meu = _norm(usuario)
    if not meu: return []
    hit = _lista.get(meu)
    if hit and time.time() - hit[0] < 60: return hit[1]
    try:
        c = sqlite3.connect('file:%s?mode=ro' % SEERR_DB, uri=True, timeout=5)
        uid = next((i for i, jf in c.execute('select id, jellyfinUserId from user') if _norm(jf) == meu), None)
        rows = [] if uid is None else list(c.execute(
            'select tmdbId, mediaType, createdAt from watchlist where requestedById = ?', (uid,)))
        c.close()
    except Exception:
        return hit[1] if hit else []
    slugs, cache = _lb_slugs(uid)
    ordem_lb = {}
    for i, slug in enumerate(slugs):
        v = cache.get(slug)
        if v and v[1] != 'tv': ordem_lb.setdefault((str(v[0]), 'movie'), i)
        elif v: ordem_lb.setdefault((str(v[0]), 'tv'), i)
    novos, lote = [], []
    for tmdb, tipo, cri in rows:
        chave = (str(tmdb), 'tv' if tipo == 'tv' else 'movie')
        item = {'tmdbId': int(tmdb), 'mediaType': chave[1], 'addedAt': None,
                'source': 'letterboxd' if chave in ordem_lb else 'moonfin'}
        if (cri or '')[:19] > FIM_LOTE:
            d = _utc(cri)
            item['addedAt'] = d.strftime('%Y-%m-%dT%H:%M:%S-03:00') if d else None
            novos.append(((cri or '')[:19], item))
        else:
            lote.append((ordem_lb.get(chave, 10 ** 6), int(tmdb), item))
    out = [x[1] for x in sorted(novos, key=lambda x: x[0], reverse=True)] + [x[2] for x in sorted(lote, key=lambda x: (x[0], x[1]))]
    _lista[meu] = (time.time(), out)
    return out

def pedidos(agora=None, usuario=None, todos=False, com_lista=None):
    """usuario: id do Jellyfin do dono do token. Sem ele (ou todos=True), devolve os pedidos de todo mundo."""
    agora = agora or datetime.datetime.now()
    out = []
    dono = donos() if usuario and not todos else {}
    meu = _norm(usuario)
    vivo = {x['req_id']: x for x in seerr_vivo()}
    linhas = list(_rows())
    rd = _rd_state()
    no_registro = {str(r.get('req_id')) for r in linhas}
    # pedido aprovado que o registro ainda nao viu (ele roda a cada 5 min): entra na hora, como "pedido".
    # status do pedido no Seerr: 1 aguardando aprovacao, 2 aprovado, 3 recusado, 4 falhou, 5 concluido.
    for v in vivo.values():
        if v['req_id'] in no_registro or v['req_status'] not in (2, 4, 5) or not v['criado']: continue
        linhas.append({'req_id': v['req_id'], 'tipo': 'show' if v['tipo'] == 'tv' else 'movie', 'tmdb': v['tmdb'],
                       'titulo': '', 'pedido': v['criado'].strftime('%Y-%m-%d %H:%M')})
    abertos = []
    for r in linhas:
        v = vivo.get(str(r.get('req_id')))
        if not (v and v['media_status'] == 5) and _etapa(r) != 'pronto': abertos.append(str(r.get('tmdb') or ''))
    riven = _riven_itens(abertos)
    for r in linhas:
        if dono and dono.get(str(r.get('req_id'))) not in (None, meu): continue
        e = _etapa(r)
        v = vivo.get(str(r.get('req_id')))
        # o Seerr ja marcou como disponivel: pronto, sem esperar o registro.
        if v and v['media_status'] == 5 and e != 'pronto':
            e = 'pronto'
            r = dict(r, jellyfin=(v['atualizado'] or agora).strftime('%Y-%m-%d %H:%M'))
        rq = str(r.get('req_id'))
        # recusado no Seerr: some da lista; falhou: precisa de atencao.
        if v and v['req_status'] == 3: continue
        if v and v['req_status'] == 4 and e != 'pronto': e = 'atencao'
        quando = {
            'pedido': _t(r.get('pedido')),
            'busca': _t(r.get('indexed')) or _t(r.get('riven_pedido')),
            'preparo': _t(r.get('scraped')),
            'biblioteca': _t(r.get('downloaded')) or _t(r.get('completed')) or _t(r.get('symlink')),
            # a coluna jellyfin muda quando o arquivo e trocado (troca de versao); o pronto vale a 1a vez.
            'pronto': min([t for t in (_t(r.get('jellyfin')), _t(r.get('completed'))) if t], default=None) if _t(r.get('jellyfin')) else None,
        }
        if not quando['pedido']: continue
        # o registro guarda a 1a vez de cada coluna; re-buscas podem deixar horarios fora de ordem.
        fim = quando['pronto']
        prev = None
        for k in ETAPAS:
            v = quando[k]
            if v and fim and v > fim: v = fim
            if v and prev and v < prev: v = prev
            quando[k] = v
            if v: prev = v
        # o registro e o Seerr trazem a hora do arquivo; vale a hora em que o pedido foi visto pronto.
        if e == 'pronto': quando['pronto'] = _hora_pronto(rq, agora) or quando['pronto']
        if e == 'pronto' and (agora - quando['pronto']).total_seconds() > JANELA_PRONTO_H * 3600: continue
        if e != 'pronto' and (agora - quando['pedido']).days > JANELA_ABERTO_D: continue
        try:
            fase, passo, prog, det, lento, hor, versao = ao_vivo(r, e, quando, agora, riven, rd)
        except Exception:
            fase, passo, prog, det, lento, versao = ('pronto' if e == 'pronto' else e if e in ('em_breve', 'atencao') else 'fila'), None, None, None, False, None
            hor = {'pedido': quando['pedido'], 'fila': quando['busca'] or quando['pedido'], 'preparo': quando['preparo'], 'pronto': quando['pronto']}
        if fase == 'pronto' and r.get('tipo') != 'show':
            # entrou outra versao antes da escolhida: ainda em andamento ate a troca (ou ate o limite).
            p0 = hor.get('pronto') or agora
            if (agora - p0).total_seconds() < TROCA_MIN * 60 and _provisoria(str(r.get('tmdb') or ''), r.get('imdb')):
                _visto('prov:%s' % rq, agora)
                fase, passo, prog, det, lento = 'preparo', 'trocando', None, None, False
                hor.pop('pronto', None)
            elif 'prov:%s' % rq in _carrega_vistos():
                hor['pronto'] = _visto('troca:%s' % rq, agora)
                quando = dict(quando, pronto=hor['pronto'])
        if fase != 'pronto': _aberto[rq] = agora
        leg = bool((r.get('ptbr') or '').strip())
        if fase == 'pronto' and e != 'pronto':
            e, quando = 'pronto', dict(quando, pronto=hor.get('pronto'))
        # filme pronto mas sem legenda: apps novos mostram a etapa "Legenda"; "fase" continua pronto para os antigos.
        leg_estado = None
        com_legenda = r.get('tipo') != 'show' and not (fase == 'pronto' and _audio_so_pt(r.get('imdb')))
        if fase == 'pronto' and com_legenda:
            leg_estado, completo = _legenda(r, hor.get('pronto'), agora)
            leg = leg_estado == 'pronta'
            if completo: hor['completo'] = completo
        # etapa antiga (apps ainda nao atualizados), agora sem dizer "busca" para o que so esta na fila.
        if fase == 'fila': e = 'pedido'
        elif fase == 'preparo': e = {'procurando': 'busca', 'biblioteca': 'biblioteca'}.get(passo, 'preparo')
        elif fase in ('em_breve', 'atencao'): e = fase
        if fase == 'fila': tit, sub = 'Na fila', det
        elif fase == 'preparo': tit, sub = PASSO.get(passo, 'Preparando'), det
        elif fase == 'pronto': tit, sub = TEXTO['pronto'][0], ('Legenda em português pronta' if leg else 'Legenda em português chegando')
        if leg_estado == 'nao_veio': tit, sub = 'Pronto, sem legenda em português', None
        else: tit, sub = TEXTO[fase][0], det or TEXTO[fase][1]
        idx = ETAPAS.index(e) if e in ETAPAS else None
        hor_iso = {k: _iso(v) for k, v in hor.items() if v}
        out.append({
            'pedido_id': r.get('req_id'), 'meu': bool(meu) and dono.get(str(r.get('req_id'))) == meu, 'tipo': r.get('tipo'), 'tmdb': r.get('tmdb'), 'imdb': r.get('imdb') or None,
            'titulo': r.get('titulo'), 'etapa': e, 'indice': idx, 'total': len(ETAPAS) - 1,
            'fase': fase, 'passo': passo, 'versao': versao, 'lento': lento,
            'texto': tit, 'detalhe': sub, 'progresso': prog,
            'legenda_ptbr': leg, 'legenda': leg_estado, 'etapa_legenda': com_legenda,
            # horarios antigos (pedido, preparo, pronto) mais "fila"; "busca" saiu: dizia busca para a fila.
            'horarios': hor_iso,
        })
    out.sort(key=lambda x: x['horarios'].get('pedido') or '', reverse=True)
    res = {'atualizado': _iso(datetime.datetime.fromtimestamp(_cache['mtime'])) if _cache['mtime'] else None,
           'pedidos': out}
    if com_lista if com_lista is not None else _pediu_lista():
        res['minha_lista'] = minha_lista(usuario)
    return res

# ---------------------------------------------------------------------------
# Andamento ao vivo (25/12): tres fases que o app mostra (fila, preparo, pronto), lidas na hora das fontes
# reais, em vez do registro de 5 em 5 min. Regras: so dizer o que esta acontecendo de fato; porcentagem so
# quando medida (download fora do cache no Real-Debrid); textos impessoais e sem nomes de bastidor.
# Fontes (detalhes em /mnt/project-files/moonfin-andamento/fontes-ao-vivo.md):
#   Riven (Postgres no container, datas em hora de Brasilia sem fuso): indexed_at sem scraped_at = na fila.
#   /var/lib/homelab-rd-uncached/state.json: last/done/reserva/active.<id do Riven>.
#   link do filme na biblioteca (lstat, 1a vez guardada) e jellyfin.db (1a vez que a linha aparece).
#   reservas/<tmdb>.json do homelab-versoes: versao escolhida no pedido.
import re, subprocess

RIVEN_DB = os.environ.get('PEDIDOS_RIVEN_DB', 'media-riven-db')
RD_STATE = os.environ.get('PEDIDOS_RD_STATE', '/var/lib/homelab-rd-uncached/state.json')
LIB_MOVIES = os.environ.get('PEDIDOS_LIB_MOVIES', '/home/fernando/media-stack/library/movies')
JF_DB = os.environ.get('PEDIDOS_JF_DB', '/home/fernando/media-stack/jellyfin-config/data/data/jellyfin.db')
VERSOES = os.environ.get('PEDIDOS_VERSOES', os.path.expanduser('~/.local/state/homelab-versoes'))
VISTOS = os.path.join(VERSOES, 'pedidos_vistos.json')
VIDEO = ('.mkv', '.mp4', '.m4v', '.avi', '.ts', '.webm', '.mov')
FALHA = ('rd-filtro-nome', 'rd-bloqueado', 'giveup')
# alem disto, a etapa fica amarela ("mais longa que o normal")
LENTO_MIN = {'fila': 15, 'preparo': 30, 'biblioteca': 10}
FASES = ['fila', 'preparo', 'pronto']
BAZARR = os.environ.get('PEDIDOS_BAZARR', '/home/fernando/media-stack/bazarr-config')
# a busca da chegada acha em 6 a 11 s (medido em 25/12); sem nada depois disto, ela nao achou
LEGENDA_BUSCA_MIN = 3
# ultimo recurso, so quando o Bazarr nao diz nada (filme ainda sem linha, provedor em pausa por cota)
LEGENDA_MIN = 30
# versao provisoria: depois disto deixa de esperar pela troca
TROCA_MIN = 60
PASSO = {'procurando': 'Procurando uma versão', 'baixando': 'Baixando na nuvem',
         'biblioteca': 'Adicionando à biblioteca', 'trocando': 'Trocando pela versão escolhida'}
_riven = {'t': 0, 'chave': None, 'rows': {}}
_vistos = None

def _riven_itens(tmdbs):
    """tmdb -> linha do MediaItem do Riven (so leitura, cache de 15 s, uma consulta para todos)."""
    tmdbs = sorted({t for t in tmdbs if re.fullmatch(r'\d+', t or '')})
    if not tmdbs: return {}
    if time.time() - _riven['t'] < 15 and _riven['chave'] == tmdbs: return _riven['rows']
    sql = ('select tmdb_id,id,type,last_state,indexed_at,scraped_at,symlinked,symlinked_at from "MediaItem" '
           "where type in ('movie','show') and tmdb_id in (%s)" % ','.join("'%s'" % t for t in tmdbs))
    rows = {}
    try:
        p = subprocess.run(['docker', 'exec', '-i', RIVEN_DB, 'sh', '-c',
                            'PGOPTIONS="-c default_transaction_read_only=on" psql -q -At -F "\t" '
                            '-U "$POSTGRES_USER" -d "$POSTGRES_DB"'],
                           input=sql, capture_output=True, text=True, timeout=10)
        for ln in p.stdout.splitlines():
            c = ln.split('\t')
            if len(c) < 8: continue
            rows[(c[0], c[2])] = {'id': c[1], 'estado': c[3], 'indexed': _tr(c[4]), 'scraped': _tr(c[5]),
                                  'symlinked': c[6] == 't', 'symlinked_at': _tr(c[7])}
        if p.returncode != 0: rows = _riven['rows']
    except Exception:
        rows = _riven['rows']
    _riven.update(t=time.time(), chave=tmdbs, rows=rows)
    return rows

def _tr(s):
    """data do Riven (hora de Brasilia, sem fuso, com fracao) -> datetime local."""
    s = (s or '').strip()
    if not s: return None
    try: return datetime.datetime.strptime(s[:19], '%Y-%m-%d %H:%M:%S')
    except ValueError: return None

def _ep(x):
    try: return datetime.datetime.fromtimestamp(float(x)) if x else None
    except (TypeError, ValueError): return None

def _rd_state():
    try:
        with open(RD_STATE, encoding='utf-8') as f: return json.load(f)
    except Exception:
        return {}

def _sub(d, k, rid):
    v = d.get(k)
    return v.get(rid) if isinstance(v, dict) else d.get('%s.%s' % (k, rid))

def _carrega_vistos():
    global _vistos
    if _vistos is None:
        try:
            with open(VISTOS, encoding='utf-8') as f: _vistos = json.load(f)
        except Exception:
            _vistos = {}
    return _vistos

def _visto(chave, quando):
    """Guarda a 1a vez que algo foi visto (link na biblioteca, item no Jellyfin) e devolve essa vez."""
    v = _carrega_vistos()
    if chave in v:
        return datetime.datetime.strptime(v[chave], '%Y-%m-%d %H:%M:%S')
    v[chave] = quando.strftime('%Y-%m-%d %H:%M:%S')
    try:
        tmp = VISTOS + '.tmp'
        with open(tmp, 'w', encoding='utf-8') as f: json.dump(v, f)
        os.replace(tmp, VISTOS)
    except Exception:
        pass
    return quando

_aberto = {}

def _hora_pronto(rq, agora):
    """Hora em que o pedido foi visto pronto. So marca agora se ele estava aberto ha poucos minutos."""
    chave = 'jf:%s' % rq
    v = _carrega_vistos().get(chave)
    if v: return datetime.datetime.strptime(v, '%Y-%m-%d %H:%M:%S')
    antes = _aberto.get(rq)
    if antes and (agora - antes).total_seconds() <= 300: return _visto(chave, agora)
    return None

def _link_filme(imdb):
    """Caminho do link de video do filme na biblioteca (sem tocar no mount), ou None."""
    if not re.fullmatch(r'tt\d+', imdb or ''): return None
    try:
        d = next((e.path for e in os.scandir(LIB_MOVIES) if '{imdb-%s}' % imdb in e.name), None)
        if not d: return None
        for e in os.scandir(d):
            n = e.name.lower()
            if n.endswith(VIDEO) and ' - roku' not in n and e.is_symlink(): return e.path
    except OSError:
        return None
    return None

def _srt_ptbr(imdb):
    """Hora da legenda em portugues na pasta do filme, ou None (o registro so ve de 5 em 5 min)."""
    link = _link_filme(imdb)
    if not link: return None
    try:
        t = [e.stat(follow_symlinks=False).st_mtime for e in os.scandir(os.path.dirname(link))
             if re.search(r'\.(por|pob|pt|pt-br|pt_br)(\.[a-z]+)*\.(srt|ass)$', e.name.lower())]
    except OSError:
        return None
    return datetime.datetime.fromtimestamp(min(t)) if t else None

def _audio_so_pt(imdb):
    """Todo o audio do filme e em portugues: nao ha legenda a esperar. Na duvida, False."""
    link = _link_filme(imdb)
    if not link: return False
    path = '/mnt/library/movies/' + os.path.relpath(link, LIB_MOVIES)
    try:
        c = sqlite3.connect('file:%s?mode=ro' % JF_DB, uri=True, timeout=5)
        langs = [x[0] for x in c.execute('select s.Language from MediaStreamInfos s join BaseItems b on b.Id = s.ItemId '
                                         'where b.Path=? and s.StreamType=0', (path,))]
        c.close()
        return bool(langs) and all((x or '').lower() in ('por', 'pt', 'pt-br', 'pob') for x in langs)
    except Exception:
        return False

def _provisoria(tmdb, imdb):
    """True enquanto o arquivo entregue nao e o escolhido no pedido e a troca ainda pode acontecer.
    Regra: alvo do link do filme x arquivo da reserva; com "aplicada" a tentativa ja terminou."""
    if not re.fullmatch(r'\d+', tmdb or ''): return False
    link = _link_filme(imdb)
    if not link: return False
    try:
        with open(os.path.join(VERSOES, 'reservas', '%s.json' % tmdb), encoding='utf-8') as f: res = json.load(f)
        if res.get('aplicada'): return False
        fixar = res.get('fixar') if isinstance(res.get('fixar'), dict) and res['fixar'].get('hash') else None
        if fixar:
            with open(os.path.join(VERSOES, 'cache', '%s.json' % tmdb), encoding='utf-8') as f: cache = json.load(f)
            arq = next((c.get('file') for c in cache.get('cands', []) if c.get('hash') == fixar['hash']), None)
        else:
            arq = ((res.get('perfis') or {}).get('geral') or {}).get('arquivo')
        if not arq: return False
        return os.path.basename(os.readlink(link)) != os.path.basename(arq)
    except Exception:
        return False

def _bazarr(imdb):
    """O que o Bazarr sabe da legenda pt-BR do filme: falta, ultima busca sem resultado, criado, provedor em pausa.
    None quando ele ainda nao tem o filme ou nao calculou o que falta."""
    if not re.fullmatch(r'tt\d+', imdb or ''): return None
    try:
        c = sqlite3.connect('file:%s?mode=ro' % os.path.join(BAZARR, 'db', 'bazarr.db'), uri=True, timeout=5)
        row = c.execute('select missing_subtitles, failedAttempts, created_at_timestamp, profileId from table_movies where imdbId=?',
                        (imdb,)).fetchone()
        c.close()
        if not row or row[0] is None or row[3] is None: return None
        epocas = [float(x) for x in re.findall(r"'pb', (\d+(?:\.\d+)?)", str(row[1] or ''))]
        try: criado = datetime.datetime.strptime(str(row[2])[:19], '%Y-%m-%d %H:%M:%S')
        except ValueError: criado = None
        try:
            with open(os.path.join(BAZARR, 'config', 'throttled_providers.dat'), encoding='utf-8') as f: pausa = 'opensubtitlescom' in f.read()
        except OSError:
            pausa = False
        return {'falta': "'pb'" in row[0], 'criado': criado, 'pausa': pausa,
                'falhou': datetime.datetime.fromtimestamp(max(epocas)) if epocas else None}
    except Exception:
        return None

def _legenda(r, pronto, agora):
    """(estado, hora em que tudo ficou completo). Estado: pronta, buscando ou nao_veio (passou do limite)."""
    pronto = pronto or agora
    v = (r.get('ptbr') or '').strip()
    if v: return 'pronta', max(pronto, _t(v) or pronto)
    srt = _srt_ptbr(r.get('imdb'))
    if srt: return 'pronta', max(pronto, srt)
    b = _bazarr(r.get('imdb'))
    # logo ao criar o filme, "nada falta" pode ser so "ainda nao calculei": espera 1 min para acreditar.
    if b and not b['falta'] and (not b['criado'] or (agora - b['criado']).total_seconds() > 60): return 'pronta', pronto
    limite = pronto + datetime.timedelta(minutes=LEGENDA_MIN)
    if b and b['falta'] and not b['pausa']:
        if b['falhou'] and b['falhou'] >= pronto: limite = min(limite, b['falhou'])
        limite = min(limite, max(pronto, b['criado'] or pronto) + datetime.timedelta(minutes=LEGENDA_BUSCA_MIN))
    return ('nao_veio', limite) if agora >= limite else ('buscando', None)

def _no_jellyfin(link):
    if not link: return False
    path = '/mnt/library/movies/' + os.path.relpath(link, LIB_MOVIES)
    try:
        c = sqlite3.connect('file:%s?mode=ro' % JF_DB, uri=True, timeout=5)
        row = c.execute('select RunTimeTicks from BaseItems where Path=?', (path,)).fetchone()
        c.close()
        return bool(row and row[0])
    except Exception:
        return False

def _versao(tmdb):
    """A versao escolhida no pedido, em palavras ("1080p · HEVC · 5 GB"), ou None se nao houve escolha."""
    if not re.fullmatch(r'\d+', tmdb or ''): return None
    try:
        with open(os.path.join(VERSOES, 'reservas', '%s.json' % tmdb), encoding='utf-8') as f: res = json.load(f)
    except Exception:
        return None
    esc = res.get('fixar') if isinstance(res.get('fixar'), dict) and res['fixar'].get('hash') else None
    perfis = res.get('perfis') or {}
    if not esc:
        esc = perfis.get('geral') or next(iter(perfis.values()), None)
    if not isinstance(esc, dict): return None
    if esc.get('resumo'): return esc['resumo']
    try:
        with open(os.path.join(VERSOES, 'cache', '%s.json' % tmdb), encoding='utf-8') as f: cache = json.load(f)
        d = next((c.get('d') or {} for c in cache.get('cands', []) if c.get('hash') == esc.get('hash')), None)
    except Exception:
        d = None
    if not d: return 'Versão escolhida no pedido'
    partes = [d.get('res'), (d.get('codec') or '').upper() or None,
              ('%s GB' % round(float(d['size_gb']))) if d.get('size_gb') else None]
    return ' · '.join(p for p in partes if p) or None

def ao_vivo(r, e, quando, agora, riven, rd):
    """Fase real do pedido agora: (fase, passo, progresso, detalhe, lento, horarios novos, versao)."""
    tmdb, tipo = str(r.get('tmdb') or ''), r.get('tipo')
    versao = _versao(tmdb) if tipo != 'show' else None
    hor = {'pedido': quando.get('pedido')}
    if e in ('pronto', 'em_breve'):
        hor.update(fila=quando.get('busca') or quando.get('pedido'), preparo=quando.get('preparo'), pronto=quando.get('pronto'))
        return e, None, None, None, False, hor, versao
    it = riven.get((tmdb, 'show' if tipo == 'show' else 'movie')) or {}
    rid = it.get('id')
    fila = it.get('indexed') or quando.get('busca') or quando.get('pedido')
    hor['fila'] = fila
    if it.get('estado') == 'Unreleased':
        return 'em_breve', None, None, None, False, hor, versao
    reserva = _sub(rd, 'reserva', rid) if rid else None
    ativo = _sub(rd, 'active', rid) if rid else None
    done = _sub(rd, 'done', rid) if rid else None
    ultimo = _ep(_sub(rd, 'last', rid)) if rid else None
    link = _link_filme(r.get('imdb')) if tipo != 'show' else None
    passo, prog, ini = None, None, None
    if link:
        try: t_link = datetime.datetime.fromtimestamp(os.lstat(link).st_mtime)
        except OSError: t_link = agora
        t_link = _visto('link:%s' % r.get('req_id'), t_link)
        if _no_jellyfin(link):
            hor.update(preparo=min([t for t in (it.get('scraped'), ultimo, t_link) if t and (not fila or t >= fila)], default=t_link), pronto=_visto('jf:%s' % r.get('req_id'), agora))
            return 'pronto', None, None, None, False, hor, versao
        passo, ini = 'biblioteca', t_link
    elif isinstance(ativo, dict):
        passo, ini = 'baixando', _ep(ativo.get('started')) or ultimo
        lp = ativo.get('last_prog')
        if isinstance(lp, (int, float)) and 0 <= lp <= 100: prog = lp / 100.0
    elif isinstance(reserva, dict) and reserva.get('acionado') and not reserva.get('fim'):
        passo, ini = 'baixando', _ep(reserva.get('acionado'))
    elif isinstance(reserva, dict) and reserva.get('fim') and reserva.get('ok'):
        # atalho entregou na nuvem; falta so o link da biblioteca aparecer.
        passo, ini = 'biblioteca', _ep(reserva.get('fim')) or _ep(reserva.get('acionado'))
    elif e == 'atencao' or (isinstance(done, dict) and done.get('how') in FALHA) or it.get('estado') == 'Failed':
        return 'atencao', None, None, TEXTO['atencao'][1], False, hor, versao
    elif ultimo and (not it.get('scraped') or ultimo >= it['scraped']):
        passo, ini = 'baixando', ultimo
    elif it.get('scraped') and (not it.get('indexed') or it['scraped'] >= it['indexed']):
        passo, ini = (None if versao else 'procurando'), it['scraped']
    elif not it and quando.get('preparo'):
        # sem o Riven (consulta falhou): cai no registro, sem inventar o passo.
        passo, ini = ('biblioteca' if quando.get('biblioteca') else None), quando.get('biblioteca') or quando.get('preparo')
    if passo is None and ini is None:
        mins = (agora - fila).total_seconds() / 60 if fila else 0
        lento = mins > LENTO_MIN['fila']
        return 'fila', None, None, ('Fila mais longa que o normal.' if lento else 'Aguardando outros pedidos.'), lento, hor, versao
    hor['preparo'] = min([t for t in (it.get('scraped'), ultimo, ini) if t and (not fila or t >= fila)], default=ini)
    mins = (agora - (ini or hor['preparo'] or agora)).total_seconds() / 60
    lento = prog is None and mins > LENTO_MIN['biblioteca' if passo == 'biblioteca' else 'preparo']
    return 'preparo', passo, prog, ('Demorando mais que o normal.' if lento else None), lento, hor, versao

if __name__ == '__main__':
    import json, sys
    print(json.dumps(donos(), indent=0)[:600])
    u = sys.argv[1] if len(sys.argv) > 1 else None
    print(json.dumps([(x['pedido_id'], x['titulo'], x['etapa'], x['meu']) for x in pedidos(usuario=u)['pedidos']], ensure_ascii=False))
