// Localhost-only bridge for the Pencraft browser extension (Chrome/Edge).
// A small HTTP server with a minimal WebSocket endpoint on 127.0.0.1. Every
// WebSocket connection must present the per-install secret token. The bridge
// reuses the app's own built-in checker and AI endpoint; nothing goes to a
// Pencraft server because there is no Pencraft server.

import { createHash, timingSafeEqual } from 'node:crypto'
import { createServer, type IncomingMessage, type Server, type ServerResponse } from 'node:http'
import type { Duplex } from 'node:stream'
import type { Issue, Snippet, WritingAnalysis } from '../shared/types'

export interface ExtensionBridgeDeps {
  getToken: () => string
  liveEnabled?: () => boolean
  checkOffline: (text: string) => Promise<{ issues: Issue[]; languageName: string; analysis?: WritingAnalysis }>
  checkAi: (text: string) => Promise<{ issues: Issue[]; engineLabel: string; error?: string } | null>
  addDictionaryWord: (word: string) => string[]
  getDictionary: () => string[]
  getSnippets: () => Snippet[]
  recordFix: (count: number, category?: string) => void
  /** Draft or rewrite text for the bubble's AI box. */
  write?: (instruction: string, text: string) => Promise<{ ok: boolean; text?: string; error?: string }>
}

const WS_GUID = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11'
const BASE_PORT = 47631
const MAX_MESSAGE_BYTES = 128 * 1024
const BROWSER_PROCESSES = new Set(['chrome.exe', 'msedge.exe', 'brave.exe', 'vivaldi.exe', 'opera.exe', 'arc.exe', 'chromium.exe', 'thorium.exe'])

interface Client {
  socket: Duplex
  buffer: Buffer
  fragments: Buffer[]
  fragmentBytes: number
  alive: boolean
}

export interface ExtensionStatus {
  running: boolean
  port: number
  connected: boolean
  lastHeartbeat: number | null
  browserUrl: string | null
}

function rejectUpgrade(socket: Duplex, status: string) {
  try {
    socket.write(`HTTP/1.1 ${status}\r\nConnection: close\r\nContent-Length: 0\r\n\r\n`)
  } catch {
    // ignore
  }
  socket.destroy()
}

function encodeFrame(opcode: number, payload: Buffer): Buffer {
  const len = payload.length
  let header: Buffer
  if (len < 126) {
    header = Buffer.from([0x80 | opcode, len])
  } else if (len < 65536) {
    header = Buffer.alloc(4)
    header[0] = 0x80 | opcode
    header[1] = 126
    header.writeUInt16BE(len, 2)
  } else {
    header = Buffer.alloc(10)
    header[0] = 0x80 | opcode
    header[1] = 127
    header.writeBigUInt64BE(BigInt(len), 2)
  }
  return Buffer.concat([header, payload])
}

function safeEqual(a: string, b: string): boolean {
  const left = Buffer.from(a)
  const right = Buffer.from(b)
  if (left.length !== right.length) return false
  return timingSafeEqual(left, right)
}

export class ExtensionBridge {
  private server: Server | null = null
  private port = 0
  private client: Client | null = null
  private lastHeartbeat = 0
  private fieldUntil = 0
  private fieldTimer?: ReturnType<typeof setTimeout>
  private browserUrl: string | null = null

  constructor(private readonly deps: ExtensionBridgeDeps) {}

  get running(): boolean {
    return Boolean(this.server && this.port > 0)
  }

  getStatus(): ExtensionStatus {
    const connected = this.isConnected()
    return {
      running: this.running,
      port: this.port,
      connected,
      lastHeartbeat: this.lastHeartbeat || null,
      browserUrl: connected ? this.browserUrl : null,
    }
  }

  private isConnected(): boolean {
    return Boolean(this.client?.alive && Date.now() - this.lastHeartbeat < 20_000)
  }

  isRecentlyActive(windowMs = 10_000): boolean {
    return Boolean(this.client?.alive && Date.now() - this.lastHeartbeat < windowMs)
  }

  isChromiumProcess(processName: string): boolean {
    return BROWSER_PROCESSES.has(processName.toLowerCase())
  }

  isExtensionCovered(processName: string): boolean {
    return (this.isChromiumProcess(processName) || processName.toLowerCase() === 'firefox.exe') && this.isConnected() && Date.now() < this.fieldUntil
  }

  /** Close the active extension connection, for example after the token changes. */
  disconnectClients(): void {
    const client = this.client
    if (!client) return
    try { client.socket.write(encodeFrame(0x8, Buffer.alloc(0))) } catch { /* ignore */ }
    try { client.socket.destroy() } catch { /* ignore */ }
    this.dropClient(client)
  }

  async start(): Promise<void> {
    if (this.server) return
    for (let port = BASE_PORT; port < BASE_PORT + 12; port++) {
      try {
        await this.listen(port)
        this.port = port
        return
      } catch {
        // Port busy; try the next one.
      }
    }
  }

  private listen(port: number): Promise<void> {
    return new Promise((resolve, reject) => {
      const server = createServer((req, res) => this.handleHttp(req, res))
      server.on('upgrade', (req, socket) => this.handleUpgrade(req, socket as Duplex))
      server.once('error', (error) => {
        server.close()
        reject(error)
      })
      server.listen(port, '127.0.0.1', () => {
        server.removeAllListeners('error')
        server.on('error', () => undefined)
        this.server = server
        resolve()
      })
    })
  }

  private handleHttp(req: IncomingMessage, res: ServerResponse) {
    if (req.method === 'GET' && (req.url === '/health' || req.url === '/')) {
      res.writeHead(200, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' })
      res.end(JSON.stringify({ ok: true, app: 'Pencraft', websocket: true, version: 1 }))
      return
    }
    res.writeHead(404, { 'Content-Type': 'application/json' })
    res.end(JSON.stringify({ ok: false, error: 'Not found' }))
  }

  private handleUpgrade(req: IncomingMessage, socket: Duplex) {
    try {
      const url = new URL(req.url ?? '/', `http://127.0.0.1:${this.port}`)
      const token = url.searchParams.get('token') ?? ''
      if (!token || !safeEqual(token, this.deps.getToken())) {
        rejectUpgrade(socket, '401 Unauthorized')
        return
      }
      const key = req.headers['sec-websocket-key']
      if (typeof key !== 'string' || req.headers.upgrade?.toLowerCase() !== 'websocket') {
        rejectUpgrade(socket, '400 Bad Request')
        return
      }
      const accept = createHash('sha1').update(key + WS_GUID).digest('base64')
      socket.write(
        'HTTP/1.1 101 Switching Protocols\r\n' +
          'Upgrade: websocket\r\n' +
          'Connection: Upgrade\r\n' +
          `Sec-WebSocket-Accept: ${accept}\r\n\r\n`,
      )
      if (this.client) {
        try { this.client.socket.destroy() } catch { /* ignore */ }
      }
      const client: Client = { socket, buffer: Buffer.alloc(0), fragments: [], fragmentBytes: 0, alive: true }
      this.client = client
      this.fieldUntil = 0
      this.lastHeartbeat = 0
      this.browserUrl = null
      socket.on('data', (chunk: Buffer) => this.handleData(client, chunk))
      socket.on('close', () => this.dropClient(client))
      socket.on('error', () => this.dropClient(client))
      this.send(client, { type: 'welcome', app: 'Pencraft', version: 1 })
      this.notify()
    } catch {
      rejectUpgrade(socket, '400 Bad Request')
    }
  }

  private dropClient(client: Client) {
    client.alive = false
    if (this.client === client) this.client = null
    this.notify()
  }

  private notify() {
    // The main process deduplicates UI refreshes and re-checks suppression.
    this.onChange?.()
  }

  onChange: (() => void) | null = null

  private send(client: Client, payload: Record<string, unknown>) {
    if (!client.alive) return
    try {
      client.socket.write(encodeFrame(0x1, Buffer.from(JSON.stringify(payload), 'utf8')))
    } catch {
      this.dropClient(client)
    }
  }

  private handleData(client: Client, chunk: Buffer) {
    client.buffer = client.buffer.length ? Buffer.concat([client.buffer, chunk]) : chunk
    for (;;) {
      const buf = client.buffer
      if (buf.length < 2) return
      const fin = (buf[0] & 0x80) !== 0
      const opcode = buf[0] & 0x0f
      const masked = (buf[1] & 0x80) !== 0
      let length = buf[1] & 0x7f
      let offset = 2
      if (length === 126) {
        if (buf.length < 4) return
        length = buf.readUInt16BE(2)
        offset = 4
      } else if (length === 127) {
        if (buf.length < 10) return
        const big = buf.readBigUInt64BE(2)
        if (big > BigInt(MAX_MESSAGE_BYTES)) {
          this.dropClient(client)
          return
        }
        length = Number(big)
        offset = 10
      }
      if (length > MAX_MESSAGE_BYTES) {
        this.dropClient(client)
        return
      }
      let mask: Buffer | null = null
      if (masked) {
        if (buf.length < offset + 4) return
        mask = buf.subarray(offset, offset + 4)
        offset += 4
      }
      if (buf.length < offset + length) return
      const payload = Buffer.from(buf.subarray(offset, offset + length))
      if (mask) for (let i = 0; i < payload.length; i++) payload[i] ^= mask[i & 3]!
      client.buffer = buf.subarray(offset + length)

      if (opcode === 0x8) {
        try { client.socket.write(encodeFrame(0x8, Buffer.alloc(0))) } catch { /* ignore */ }
        this.dropClient(client)
        return
      }
      if (opcode === 0x9) {
        try { client.socket.write(encodeFrame(0xA, payload)) } catch { /* ignore */ }
        continue
      }
      if (opcode === 0xA) continue
      if (opcode === 0x1 || opcode === 0x2 || opcode === 0x0) {
        if (opcode !== 0x0) {
          client.fragments = []
          client.fragmentBytes = 0
        }
        client.fragments.push(payload)
        client.fragmentBytes += payload.length
        if (client.fragmentBytes > MAX_MESSAGE_BYTES) {
          this.dropClient(client)
          return
        }
        if (fin) {
          const full = Buffer.concat(client.fragments).toString('utf8')
          client.fragments = []
          client.fragmentBytes = 0
          try {
            this.handleMessage(client, JSON.parse(full) as Record<string, unknown>)
          } catch {
            // Ignore malformed messages.
          }
        }
      }
    }
  }

  private handleMessage(client: Client, msg: Record<string, unknown>) {
    const type = typeof msg.type === 'string' ? msg.type : ''
    const id = typeof msg.id === 'string' ? msg.id : typeof msg.id === 'number' ? String(msg.id) : ''
    if ((type === 'check' || type === 'check_ai') && this.deps.liveEnabled?.() === false) {
      this.send(client, { type: type === 'check' ? 'check_result' : 'ai_result', id, issues: [], error: 'Live checking paused' })
      return
    }
    switch (type) {
      case 'ping':
        this.send(client, { type: 'pong', id })
        break
      case 'field-focus': {
        if (client !== this.client) break
        clearTimeout(this.fieldTimer)
        this.fieldUntil = msg.active === true ? Date.now() + 3600 : 0
        this.browserUrl = this.fieldUntil && typeof msg.url === 'string' ? msg.url.slice(0, 512) : null
        if (this.fieldUntil) this.fieldTimer = setTimeout(() => {
          this.fieldUntil = 0
          this.browserUrl = null
          this.notify()
        }, 3650)
        this.notify()
        break
      }
      case 'heartbeat': {
        this.lastHeartbeat = Date.now()
        this.browserUrl = typeof msg.url === 'string' ? msg.url.slice(0, 2000) : this.browserUrl
        this.notify()
        break
      }
      case 'check': {
        const text = typeof msg.text === 'string' ? msg.text.slice(0, 20_000) : ''
        void this.deps
          .checkOffline(text)
          .then((result) => {
            const dictionary = new Set(this.deps.getDictionary().map((word) => word.toLowerCase()))
            const issues = result.issues.filter(
              (issue) => !(issue.category === 'Spelling' && dictionary.has(issue.original.trim().toLowerCase())),
            )
            const analysis = result.analysis
            this.send(client, {
              type: 'check_result',
              id,
              issues,
              languageName: result.languageName,
              tone: analysis ? { key: analysis.tone.key, label: analysis.tone.label, confidence: analysis.tone.confidence } : undefined,
              stats: analysis ? { words: analysis.stats.words, characters: analysis.stats.characters, sentences: analysis.stats.sentences } : undefined,
            })
          })
          .catch((error: unknown) => {
            this.send(client, { type: 'check_result', id, error: error instanceof Error ? error.message : 'Check failed.' })
          })
        break
      }
      case 'get_snippets': {
        this.send(client, { type: 'snippets_result', id, snippets: this.deps.getSnippets() })
        break
      }
      case 'fix_accepted': {
        const count = typeof msg.count === 'number' && Number.isFinite(msg.count) ? msg.count : 1
        const category = typeof msg.category === 'string' ? msg.category : undefined
        try {
          this.deps.recordFix(count, category)
        } catch {
          // Insights are best effort; never break the extension flow.
        }
        break
      }
      case 'check_ai': {
        const text = typeof msg.text === 'string' ? msg.text.slice(0, 20_000) : ''
        void this.deps
          .checkAi(text)
          .then((result) => {
            if (!result) {
              this.send(client, { type: 'ai_result', id, error: 'AI is off or no AI engine is ready.' })
              return
            }
            this.send(client, { type: 'ai_result', id, issues: result.issues, engineLabel: result.engineLabel, error: result.error })
          })
          .catch((error: unknown) => {
            this.send(client, { type: 'ai_result', id, error: error instanceof Error ? error.message : 'AI check failed.' })
          })
        break
      }
      case 'write': {
        const instruction = typeof msg.instruction === 'string' ? msg.instruction.slice(0, 600) : ''
        const text = typeof msg.text === 'string' ? msg.text.slice(0, 20_000) : ''
        if (!this.deps.write) {
          this.send(client, { type: 'write_result', id, error: 'This Pencraft version cannot write from the browser.' })
          break
        }
        void this.deps
          .write(instruction, text)
          .then((result) => this.send(client, { type: 'write_result', id, text: result.text, error: result.ok ? undefined : result.error || 'The AI did not answer.' }))
          .catch((error: unknown) => this.send(client, { type: 'write_result', id, error: error instanceof Error ? error.message : 'The AI did not answer.' }))
        break
      }
      case 'add_dictionary': {
        const word = typeof msg.word === 'string' ? msg.word.trim() : ''
        if (word) this.deps.addDictionaryWord(word)
        this.send(client, { type: 'dictionary_result', id, ok: true, word })
        break
      }
      case 'hello': {
        this.lastHeartbeat = Date.now()
        this.browserUrl = typeof msg.url === 'string' ? msg.url.slice(0, 2000) : this.browserUrl
        this.notify()
        break
      }
      default:
        break
    }
  }

  stop() {
    if (this.client) {
      try { this.client.socket.destroy() } catch { /* ignore */ }
      this.client = null
    }
    try { this.server?.close() } catch { /* ignore */ }
    this.server = null
    this.port = 0
  }
}
