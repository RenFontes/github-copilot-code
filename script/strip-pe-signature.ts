// Removes the Authenticode certificate table from an embedded Windows PE helper. GitHub Copilot
// Code embeds the opentui native DLL in its CLI executable; the upstream DLL's signer URL carries
// anoma.ly, which this fork must not ship or contact. Stripping only the signature leaves the code
// bytes and all other sections untouched.

export async function stripPeAuthenticode(file: string): Promise<boolean> {
  const handle = Bun.file(file)
  if (!(await handle.exists())) return false
  const input = Buffer.from(await handle.arrayBuffer())
  if (input.length < 0x40 || input[0] !== 0x4d || input[1] !== 0x5a) return false
  const pe = input.readUInt32LE(0x3c)
  if (pe + 24 + 112 > input.length || input.toString("ascii", pe, pe + 4) !== "PE\0\0") return false
  const optional = pe + 24
  const magic = input.readUInt16LE(optional)
  const dataDirectory = optional + (magic === 0x20b ? 112 : magic === 0x10b ? 96 : -1)
  if (dataDirectory < 0 || dataDirectory + 5 * 8 > input.length) return false
  const certEntry = dataDirectory + 4 * 8
  const offset = input.readUInt32LE(certEntry)
  const size = input.readUInt32LE(certEntry + 4)
  if (size === 0 || offset === 0 || offset + size > input.length) return false
  input.writeUInt32LE(0, certEntry)
  input.writeUInt32LE(0, certEntry + 4)
  const output = offset + size === input.length ? input.subarray(0, offset) : input
  if (output === input) input.fill(0, offset, offset + size)
  await Bun.write(file, output)
  return true
}
