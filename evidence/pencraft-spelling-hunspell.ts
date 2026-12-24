// Hunspell spelling checks for every installed language pack. Uses the
// WebAssembly build of Hunspell (hunspell-asm), which loads a dictionary in
// well under a second and gives good suggestions.

import type { RawIssue } from './rules'

export interface SpellChecker {
  correct(word: string): boolean
  suggest(word: string): string[]
  close(): void
}

interface HunspellInstance {
  spell(word: string): boolean
  suggest(word: string): string[]
  dispose(): void
}

interface HunspellFactory {
  mountBuffer(contents: Uint8Array, fileName?: string): string
  unmount(path: string): void
  create(affPath: string, dictPath: string): HunspellInstance
}

let factoryPromise: Promise<HunspellFactory> | null = null
let instanceCounter = 0

async function getFactory(): Promise<HunspellFactory> {
  if (!factoryPromise) {
    factoryPromise = (async () => {
      const imported = (await import('hunspell-asm')) as unknown as {
        loadModule?: () => Promise<HunspellFactory>
        default?: { loadModule?: () => Promise<HunspellFactory> }
      }
      const loadModule = imported.loadModule ?? imported.default?.loadModule
      if (typeof loadModule !== 'function') throw new Error('The Hunspell engine could not be loaded.')
      return loadModule()
    })()
    factoryPromise.catch(() => {
      factoryPromise = null
    })
  }
  return factoryPromise
}

export async function createSpellChecker(aff: Buffer | Uint8Array, dic: Buffer | Uint8Array): Promise<SpellChecker> {
  const factory = await getFactory()
  const id = ++instanceCounter
  const affPath = factory.mountBuffer(new Uint8Array(aff), `/pencraft-${id}.aff`)
  let dicPath: string | null = null
  let instance: HunspellInstance | null = null
  const cleanup = () => {
    try {
      instance?.dispose()
    } catch {
      // ignore
    }
    instance = null
    try {
      factory.unmount(affPath)
    } catch {
      // ignore
    }
    if (dicPath) {
      try {
        factory.unmount(dicPath)
      } catch {
        // ignore
      }
      dicPath = null
    }
  }
  try {
    dicPath = factory.mountBuffer(new Uint8Array(dic), `/pencraft-${id}.dic`)
    instance = factory.create(affPath, dicPath)
  } catch (error) {
    cleanup()
    throw new Error(error instanceof Error ? `Unsupported dictionary: ${error.message}` : 'Unsupported dictionary format.')
  }
  if (!instance || typeof instance.spell !== 'function') {
    cleanup()
    throw new Error('Unsupported dictionary format.')
  }
  return {
    correct(word: string): boolean {
      try {
        return instance ? instance.spell(word) : false
      } catch {
        return false
      }
    },
    suggest(word: string): string[] {
      try {
        const list = instance ? instance.suggest(word) : []
        return Array.isArray(list) ? list : []
      } catch {
        return []
      }
    },
    close(): void {
      cleanup()
    },
  }
}

const WORD_RE = /[\p{L}\p{M}]+(?:['’\-][\p{L}\p{M}]+)*/gu
const MASK_RE = /https?:\/\/\S+|www\.\S+|\S+@\S+\.\S+/gi
const ELISIONS = new Set(['l', 'd', 'qu', 'j', 'm', 't', 's', 'c', 'n', 'jusqu', 'lorsqu', 'puisqu', 'quoiqu'])

function preserveCase(original: string, suggestion: string): string {
  if (!suggestion) return suggestion
  const first = original[0]
  if (first && first === first.toUpperCase() && first !== first.toLowerCase() && suggestion[0] === suggestion[0].toLowerCase()) {
    return suggestion[0].toUpperCase() + suggestion.slice(1)
  }
  return suggestion
}

// Skip tokens that have no letters (numbers, symbols) and all-caps cased words
// such as acronyms. Caseless scripts (Arabic, Hebrew, Hindi, Thai, ...) have
// letters but no uppercase/lowercase forms, so they must still be checked.
function isSkippableWordForm(token: string): boolean {
  const hasLower = /\p{Ll}/u.test(token)
  if (hasLower) return false
  const hasUpper = /\p{Lu}/u.test(token)
  return hasUpper || !/\p{L}/u.test(token)
}

function skipToken(token: string, text: string, start: number, end: number): boolean {
  if (token.length < 2) return true
  if (isSkippableWordForm(token)) return true
  if (/[a-z][A-Z]/.test(token)) return true
  const before = text[start - 1] ?? ''
  const after = text[end] ?? ''
  if (/[0-9@#_/\\]/.test(before) || /[0-9@#_/\\]/.test(after)) return true
  return false
}

const THAI_SCRIPT = /\p{Script=Thai}/u

// Thai does not put spaces between words, so a normal sentence arrives as one
// long token. Accept it when it can be split into dictionary words, instead
// of flagging the whole sentence as a misspelling.
function isSegmentedThai(checker: SpellChecker, token: string): boolean {
  if (!THAI_SCRIPT.test(token)) return false
  const n = token.length
  const memo = new Map<number, boolean>()
  const canSplit = (start: number): boolean => {
    if (start === n) return true
    const cached = memo.get(start)
    if (cached !== undefined) return cached
    memo.set(start, false)
    const maxEnd = Math.min(n, start + 32)
    for (let end = maxEnd; end > start; end--) {
      if (checker.correct(token.slice(start, end)) && canSplit(end)) {
        memo.set(start, true)
        return true
      }
    }
    return false
  }
  return canSplit(0)
}

function isCorrect(checker: SpellChecker, word: string): boolean {
  if (!word) return true
  if (checker.correct(word)) return true
  // Some dictionaries store lower-case headwords only; try a sentence-case
  // form before reporting a misspelling.
  if (word[0] && word[0] === word[0].toUpperCase()) {
    const lower = word[0].toLowerCase() + word.slice(1)
    if (checker.correct(lower)) return true
  }
  return false
}

function suggestionFor(checker: SpellChecker, word: string): string | null {
  if (isCorrect(checker, word)) return null
  const candidates = checker.suggest(word)
  if (!candidates || candidates.length === 0) return null
  const usable = candidates
    .map((item) => (typeof item === 'string' ? item.trim() : ''))
    .filter((item) => item.length > 0 && item.length <= 80 && item.toLowerCase() !== word.toLowerCase())
  if (usable.length === 0) return null
  // Prefer a suggestion that starts with the same letter and is close in length.
  const first = word[0]?.toLowerCase() ?? ''
  usable.sort((a, b) => {
    const score = (value: string) =>
      (value[0]?.toLowerCase() === first ? 0 : 3) + (Math.abs(value.length - word.length) > 3 ? 1 : 0)
    return score(a) - score(b)
  })
  return usable[0]
}

/**
 * Check `text` with a Hunspell dictionary. Returns raw issues with UTF-16
 * offsets that match JavaScript slices.
 */
export function checkSpelling(text: string, checker: SpellChecker): RawIssue[] {
  if (!text.trim()) return []
  const out: RawIssue[] = []
  const masked: Array<[number, number]> = []
  for (const match of text.matchAll(MASK_RE)) {
    if (match.index === undefined) continue
    masked.push([match.index, match.index + match[0].length])
  }
  const inMasked = (start: number, end: number) => masked.some(([a, b]) => start < b && end > a)

  let checkedWords = 0
  for (const match of text.matchAll(WORD_RE)) {
    if (out.length >= 40 || checkedWords >= 5000) break
    if (match.index === undefined) continue
    const token = match[0]
    const start = match.index
    const end = start + token.length
    if (inMasked(start, end)) continue
    if (skipToken(token, text, start, end)) continue

    const normalized = token.replace(/’/g, "'")
    checkedWords += 1
    if (isCorrect(checker, normalized)) continue
    if (isSegmentedThai(checker, normalized)) continue

    if (normalized.includes("'")) {
      const cut = normalized.indexOf("'")
      const prefix = normalized.slice(0, cut).toLowerCase()
      const rest = normalized.slice(cut + 1)
      const restStart = start + cut + 1
      if (cut > 0 && ELISIONS.has(prefix) && rest.length >= 2) {
        if (isCorrect(checker, rest)) continue
        const restSuggestion = suggestionFor(checker, rest)
        if (restSuggestion) {
          out.push({
            start: restStart,
            end,
            original: token.slice(cut + 1),
            replacement: preserveCase(token.slice(cut + 1), restSuggestion),
            category: 'Spelling',
            note: 'Spelling suggestion from the installed dictionary.',
          })
          continue
        }
      }
    }

    if (normalized.includes('-')) {
      let cursor = start
      let found = false
      for (const part of normalized.split('-')) {
        const partStart = cursor
        const partEnd = partStart + part.length
        cursor = partEnd + 1
        if (part.length < 2 || isSkippableWordForm(part)) continue
        if (isCorrect(checker, part)) continue
        const partSuggestion = suggestionFor(checker, part)
        if (!partSuggestion) continue
        out.push({
          start: partStart,
          end: partEnd,
          original: token.slice(partStart - start, partEnd - start),
          replacement: preserveCase(part, partSuggestion),
          category: 'Spelling',
          note: 'Spelling suggestion from the installed dictionary.',
        })
        found = true
        break
      }
      if (found) continue
    }

    const suggestion = suggestionFor(checker, normalized)
    if (!suggestion) continue
    out.push({
      start,
      end,
      original: token,
      replacement: preserveCase(token, suggestion),
      category: 'Spelling',
      note: 'Spelling suggestion from the installed dictionary.',
    })
  }
  return out
}
