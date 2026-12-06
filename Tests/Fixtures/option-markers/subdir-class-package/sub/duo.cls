\ProvidesClass{sub/duo}
\DeclareOption*{\typeout{MARK:CLASS-OPTION:\CurrentOption}}\ProcessOptions*
\LoadClass{article}
\AtEndOfClass{\typeout{MARK:CLASS:\@currpath|\@currname.\@currext|\@ptionlist{\@currname.\@currext}}}
