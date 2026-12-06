\ProvidesClass{rawprobe}[2025/01/01 Raw class option observation]
\DeclareOption*{}
\ProcessOptions\relax
\immediate\write16{RAW-CLASS:inside=\meaning\@raw@classoptionslist}
\LoadClass[11pt]{article}
