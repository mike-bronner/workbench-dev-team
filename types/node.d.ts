declare module 'node:fs' {
  export function existsSync(path: string): boolean
  export function readFileSync(path: string, encoding: 'utf8'): string
  export function writeFileSync(path: string, text: string): void
  export function statSync(path: string): { size: number }
}

declare module 'node:url' {
  export function fileURLToPath(url: URL): string
}

interface ImportMeta {
  readonly url: string
}

declare const process: {
  env: Record<string, string | undefined>
  stdin: AsyncIterable<string | Uint8Array> & { setEncoding(encoding: 'utf8'): void }
  stdout: { write(text: string): boolean }
}
