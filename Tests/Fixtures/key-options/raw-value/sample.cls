\ProvidesClass{sample}
\def\payload{Second}
\DeclareKeys{late.code={\typeout{CHECK:LATE=[#1]/[\CurrentOption]}},word.code={\typeout{CHECK:SPACE=[#1]/[\CurrentOption]}}}
\ProcessKeyOptions\LoadClass{article}
