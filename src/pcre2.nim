# Minimal PCRE2 (libpcre2-8) binding.
# Only what lq needs: compile a pattern and test whether it matches.

{.passL: "-lpcre2-8".}

type
  Pcre2Code = object      # opaque
  Pcre2MatchData = object # opaque

  Regex* = object
    code: ptr Pcre2Code
    md: ptr Pcre2MatchData

  RegexError* = object of ValueError

const
  PCRE2_UTF = 0x00080000'u32
  PCRE2_MATCH_INVALID_UTF = 0x04000000'u32
  PCRE2_ERROR_NOMATCH = -1

{.push cdecl.}
proc pcre2_compile(pattern: cstring, length: csize_t, options: uint32,
                   errorcode: ptr cint, erroroffset: ptr csize_t,
                   ccontext: pointer): ptr Pcre2Code {.importc: "pcre2_compile_8".}
proc pcre2_match_data_create_from_pattern(code: ptr Pcre2Code,
                   gcontext: pointer): ptr Pcre2MatchData {.importc: "pcre2_match_data_create_from_pattern_8".}
proc pcre2_match(code: ptr Pcre2Code, subject: cstring, length: csize_t,
                 startoffset: csize_t, options: uint32, md: ptr Pcre2MatchData,
                 mcontext: pointer): cint {.importc: "pcre2_match_8".}
proc pcre2_get_error_message(errorcode: cint, buffer: cstring,
                 bufflen: csize_t): cint {.importc: "pcre2_get_error_message_8".}
{.pop.}

proc error_message(code: cint): string =
  var buf = newString(256)
  let n = pcre2_get_error_message(code, buf.cstring, buf.len.csize_t)
  if n < 0: return "unknown PCRE2 error " & $code
  buf.setLen(n)
  buf

proc re*(pattern: string): Regex =
  ## Compile `pattern` in UTF mode. Subjects with invalid UTF-8 (possible in
  ## file names) are still matched instead of raising errors.
  var
    errcode: cint
    erroffset: csize_t
  let code = pcre2_compile(pattern.cstring, pattern.len.csize_t,
                           PCRE2_UTF or PCRE2_MATCH_INVALID_UTF,
                           addr errcode, addr erroffset, nil)
  if code.isNil:
    raise newException(RegexError,
      error_message(errcode) & " at offset " & $erroffset)
  result.code = code
  result.md = pcre2_match_data_create_from_pattern(code, nil)

proc contains*(s: string, r: Regex): bool =
  ## True if `r` matches anywhere in `s`.
  let rc = pcre2_match(r.code, s.cstring, s.len.csize_t, 0, 0, r.md, nil)
  if rc >= 0: return true
  if rc == PCRE2_ERROR_NOMATCH: return false
  raise newException(RegexError, error_message(rc))
