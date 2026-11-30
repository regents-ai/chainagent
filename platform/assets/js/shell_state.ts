export type ShellBrand = "platform"

// Nested product routes retain the Regents platform palette.
export function brandForShellApp(_app: string | undefined): ShellBrand {
  return "platform"
}
