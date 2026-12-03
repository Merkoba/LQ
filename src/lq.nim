import std/strformat
import utils
import config
import listprocs

when isMainModule:
  get_config()
  list_dir(conf().path)
  if has_output:
    toke()

  # Output to file if 
  # output is enabled
  if conf().output != "":
    try:
      writeFile(conf().output, all_output)
    except IOError as e:
      log_err(&"Error: Can't write '{conf().output}': {e.msg}")
      quit(1)