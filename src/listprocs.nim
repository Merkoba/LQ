import std/[os, nre, strformat, strutils, algorithm, terminal, times, tables]
import config
import listutils
import utils

var
 og_path* = ""
 aotfilter* = false
 filts*: Table[string, bool]
 title_printed_len* = 0
 listed = false
 first_line = false
 filter_regex_ready = false
 filter_regex: Regex

proc list_dir*(path:string, level=0)

proc make_short_path(full_path: string): string =
  if og_path == $os.DirSep:
    return full_path.strip(leading = true, trailing = false, chars = {os.DirSep})
  let prefix = &"{og_path}{os.DirSep}"
  if full_path.startsWith(prefix):
    return full_path[prefix.len .. ^1]
  return full_path

proc matches_exclude_list(short_path: string, excludes: seq[string]): bool =
  let clean_path = short_path.strip(chars = {os.DirSep})
  if clean_path == "":
    return false
  let parts = clean_path.split(os.DirSep)
  for raw_e in excludes:
    let e = raw_e.strip(chars = {os.DirSep})
    if e == "":
      continue
    if os.DirSep in e:
      if clean_path == e or
        clean_path.startsWith(&"{e}{os.DirSep}") or
        clean_path.endsWith(&"{os.DirSep}{e}") or
        clean_path.contains(&"{os.DirSep}{e}{os.DirSep}"):
          return true
    else:
      if e in parts:
        return true
  return false

proc is_user_excluded(short_path: string): bool =
  matches_exclude_list(short_path, conf().exclude)

proc is_default_excluded(short_path: string): bool =
  matches_exclude_list(short_path, conf().default_exclude)

var
  space_level = 2
  space = ""

for x in 0..<space_level:
  space.add(" ")

proc get_defsline(): string =
  return if first_line:
    if listed: "" else: "\n  "
  else:
    if listed: "" else: "  "  

proc show_files(files:seq[QFile], path:string, level=0, last=false) =
  var
    slen = 0
    cfiles = 0
  
  let termwidth = terminalWidth()
  var sline = ""

  if title_printed_len == 0:
    sline = get_defsline()
  else:
    sline = "  "
    slen = title_printed_len
    title_printed_len = 0

  let raw_width = if conf().max_width > 0: conf().max_width else: termwidth
  let limit = max(1, raw_width - 4)

  var
    current_file = QFile()
    current_index = 0

  proc space_item(s:string): string =
    return &"{s}{space}"
  
  proc check_last(): bool = 
    last and cfiles == files.len
  
  proc print_line() =
    let line = sline.strip(leading=false, trailing=true)
    log(line, check_last())
    first_line = true  
    sline = get_defsline()
    slen = 0
    if has_snippet(current_file):
      let lvl = if conf().tree: level + 1 else: level
      show_snippet(path.joinPath(current_file.path), current_file.size, lvl)
  
  proc add_to_line(s:string, clen:int) =
    sline.add(space_item(s))
    slen += clen + space_level
    inc(cfiles) 

    if listed: print_line()

  for i, file in files:
    current_index = i
    current_file = file

    let 
      fmt = format_item(file, path, level, i, files.len, last)
      s = fmt[0]
      clen = fmt[1]

    if not listed:
      let tots = slen + clen
      # Add to line
      if tots <= limit:
        add_to_line(s, clen)
        if tots == limit:
          print_line()
      elif slen == 0:
        # Single item wider than limit on an empty line
        add_to_line(s, clen)
        print_line()
      # Line overflow
      else:
        print_line()
        add_to_line(s, clen)
        if slen >= limit:
          print_line()
    # List item
    else:
      add_to_line(s, clen)
      if conf().tree:
        if file.kind == pcDir:
          let sub_path = path.joinPath(file.path)
          if not aotfilter and is_default_excluded(make_short_path(sub_path)):
            show_label("(Excluded)", level + 1)
          else:
            list_dir(sub_path, level + 1)

  if slen > 0:
    print_line()

proc list_dir*(path:string, level=0) =
  var path = path
  if level == 0: og_path = path

  var
    dirs: seq[QFile]
    files: seq[QFile]
    execs: seq[QFile]
  
  let
    do_filter = conf().filter != ""
    do_regex_filter = conf().filter.startsWith("re:")
  
  var filter = ""

  if do_regex_filter:
    if not filter_regex_ready:
      let pattern = conf().filter[3 .. ^1]
      try:
        filter_regex = re(pattern)
        filter_regex_ready = true
      except RegexError as e:
        log_err(&"Error: Invalid regex '{pattern}': {e.msg}")
        quit(1)
  else:
    filter = conf().filter

  let do_calculate_dirs = conf().dirdatesort or conf().dirsize or 
    conf().dirsizesort or conf().dirdate
  let info = get_info(path, canfail = (level == 0), follow_symlink = (level == 0))

  proc add_filt(short_path:string) =
    var sp = short_path
    filts[sp] = true
    while sp != "":
      let parent = sp.splitPath[0]
      if parent == sp: break
      sp = parent
      if sp != "":
        filts[sp] = true

  proc scan_tree_for_filter(dir: string) =
    try:
      for kind, full_path in walkDir(dir, checkDir = true):
        let short_path = make_short_path(full_path)
        let fname = full_path.extractFilename()

        if conf().no_hidden and fname.startsWith("."):
          continue

        if is_user_excluded(short_path) or is_default_excluded(short_path):
          continue

        let matches = if not do_filter:
          true
        elif do_regex_filter:
          short_path.find(filter_regex).isSome
        else:
          short_path.contains(filter)

        if matches:
          var allow = true
          if kind in {pcDir, pcLinkToDir}:
            if conf().just_files or conf().just_execs:
              allow = false
          elif kind in {pcFile, pcLinkToFile}:
            if conf().just_dirs:
              allow = false
            elif conf().just_files or conf().just_execs:
              let finfo = get_info(full_path)
              var exe = false
              if finfo.kind == pcLinkToFile:
                let (ok, tinfo) = get_target_info(full_path)
                exe = ok and tinfo.permissions.contains(fpUserExec)
              else:
                exe = finfo.permissions.contains(fpUserExec)
              if conf().just_files and exe: allow = false
              if conf().just_execs and not exe: allow = false

          if allow:
            add_filt(short_path)

        if kind == pcDir:
          scan_tree_for_filter(full_path)
    except OSError:
      discard

  proc process_file(fpath:string): bool =
    let
      full_path = path.joinPath(fpath)
      short_path = make_short_path(full_path)
      info = get_info(full_path)
  
    if conf().no_hidden and fpath.startsWith("."):
      return false
  
    if is_user_excluded(short_path):
      return false
  
    # Filter
    if aotfilter:
      if not filts.hasKey(short_path):
        return false
    else:
      if do_filter:
        if do_regex_filter:
          let m = fpath.find(filter_regex)
          if m.isNone: return false
        else:
          if not fpath.contains(filter):
            return false
      
    # Add to proper list
    case info.kind
      
    # If directory
    of pcDir, pcLinkToDir:
      if conf().just_files or conf().just_execs:
        if not (conf().tree and aotfilter and info.kind == pcDir):
          return false

      var
         size: int64 = 0
         date: int64 = 0
         perms = ""

      if do_calculate_dirs:
        let calc = calculate_dir(full_path)
        size = calc.size
        date = calc.date
      if conf().permissions:
        perms = posix_perms(info)
      if (conf().datesort2 or (conf().mix and (conf().datesort or conf().dirdatesort))) and
        not conf().dirdate and not conf().dirdatesort:
          date = info.lastWriteTime.toUnix()
      if (conf().sizesort2 or (conf().mix and (conf().sizesort or conf().dirsizesort))) and
        not conf().dirsize and not conf().dirsizesort:
          size = info.size
      let qf = QFile(kind:info.kind, path:fpath, size:size, date:date, perms:perms, exe:false)
      dirs.add(qf)
              
    # If file
    of pcFile, pcLinkToFile:
      var
        size = info.size
        date: int64 = 0
        perms = ""
        exe = false

      if info.kind == pcLinkToFile:
        let (target_ok, target_info) = get_target_info(full_path)
        if target_ok:
          size = target_info.size
          exe = target_info.permissions.contains(fpUserExec)
      else:
        exe = info.permissions.contains(fpUserExec)

      if conf().size or conf().sizesort or conf().datesort or conf().dirdatesort or conf().permissions or conf().date:
        if conf().datesort or conf().dirdatesort or conf().date:
          date = info.lastWriteTime.toUnix()
        if conf().permissions:
          perms = posix_perms(info)
      
      let qf = QFile(kind:info.kind, path:fpath, size:size, date:date, perms:perms, exe:exe)

      if conf().just_dirs: return false
      if conf().just_files and exe: return false
      if conf().just_execs and not exe: return false

      if exe:
        if conf().mix_files: files.add(qf)
        else: execs.add(qf)
      else: files.add(qf)
    
    return false
  
  proc sort_list(list: var seq[QFile], is_mixed = false) =
    if list.len == 0: return
    let kind = list[0].kind
    
    let by_size = if is_mixed:
      conf().sizesort or conf().dirsizesort
    else:
      (conf().sizesort and (kind == pcFile or kind == pcLinkToFile)) or
      ((kind == pcDir or kind == pcLinkToDir) and (conf().dirsizesort or conf().sizesort2))

    let by_date = if is_mixed:
      conf().datesort or conf().dirdatesort
    else:
      (conf().datesort and (kind == pcFile or kind == pcLinkToFile)) or
      ((kind == pcDir or kind == pcLinkToDir) and (conf().dirdatesort or conf().datesort2))

    if by_size:
      list = list.sortedByIt(it.size)
      if not conf().reverse:
        list.reverse()
    elif by_date:
      list = list.sortedByIt(it.date)
      if not conf().reverse:
        list.reverse()
    else:
      list = list.sortedByIt(it.path.toLowerAscii)
      if conf().reverse:
        list.reverse()
        
  proc sort_lists() =
    sort_list(dirs)
    sort_list(files)
    sort_list(execs)
      
  proc do_all(last=false) =
    if not conf().mix: sort_lists()
    var all = dirs & files & execs
    if conf().mix:
      sort_list(all, is_mixed = true)
      show_files(all, path, level, last)
    else:
      show_files(all, path, level, last)
      
  proc total_files(): int =
    dirs.len + files.len + execs.len
  
  # # # - M A I N - # # #

  listed = conf().list or conf().tree or conf().snippets

  # Check files ahead of time if filtering or file-filtering a tree
  if level == 0 and conf().tree and info.kind in {pcDir, pcLinkToDir} and
    (do_filter or conf().just_files or conf().just_execs):
      aotfilter = true
      scan_tree_for_filter(path)
      if filts.len == 0:
        return

  if info.kind == pcFile or
  info.kind == pcLinkToFile:
    conf().prefix = true
    conf().permissions = true
    conf().size = true
    conf().date = true
    let split = path.splitPath()
    og_path = split[0]
    path = split[0]
    discard process_file(split[1])
  
  else: # If it's a directory check every file in it
    try:
      block filesblock: 
        for file in walkDir(path, relative = true, checkDir = true):
          if process_file(file.path): break filesblock
    except OSError:
      if level == 0:
        log_err(&"Error: Can't read '{path}'")
        quit(1)
      else:
        show_label("(Permission denied)", level)
        return
  
  if level == 0 and total_files() == 0:
    return

  if level == 0:
    toke()
  
  # Only tree mode gets spaced

  do_all(true)