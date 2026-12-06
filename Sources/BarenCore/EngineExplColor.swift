// Initial l3color state from l3kernel 2025-01-18. These are the format's
// ordinary TeX variables, not a replacement implementation of the color API.
// The real backend is still loaded and unsupported driver operations fail.
// See Notices/LaTeX-color-initialization.md for provenance and scope.
extension EngineJob {
    static let explColorDefinitions = #"""
    \ExplSyntaxOn
    % These integer slots are already part of the pinned format's allocated
    % range. Restore their identity without advancing the allocation cursor.
    \countdef\l__color_internal_int=121~
    \countdef\g__color_model_int=122~
    \let\s__color_stop\relax \let\s__color_mark\relax
    \def\l__color_current_tl{{gray}{0}}
    % The format has already defined the eight basic colors. Its scratch
    % token lists retain the final blue/rgb definition, as the original does.
    \def\l__color_internal_tl{rgb}
    \let\l__color_model_tl\c_empty_tl
    \let\l__color_value_tl\c_empty_tl
    \let\l__color_next_model_tl\c_empty_tl
    \let\l__color_next_value_tl\c_empty_tl
    \let\l_color_fixed_model_tl\c_empty_tl
    \def\l__color_named_tl{{rgb}{0.0~0.0~1.0}}
    \let\l__color_ignore_error_bool\c_false_bool
    \def\l_color_math_active_tl{'}
    \let\g__color_math_seq\c_empty_seq
    \prop_new:N\l__color_internal_prop
    \def\c__color_fallback_cmyk_tl{cmyk}
    \def\c__color_fallback_gray_tl{gray}
    \def\c__color_fallback_rgb_tl{rgb}
    \prop_new:N\g__color_colorants_prop
    \prop_gput:Nnn\g__color_colorants_prop{black}{Black}
    \prop_gput:Nnn\g__color_colorants_prop{blue}{Blue}
    \prop_gput:Nnn\g__color_colorants_prop{cyan}{Cyan}
    \prop_gput:Nnn\g__color_colorants_prop{green}{Green}
    \prop_gput:Nnn\g__color_colorants_prop{magenta}{Magenta}
    \prop_gput:Nnn\g__color_colorants_prop{none}{None}
    \prop_gput:Nnn\g__color_colorants_prop{red}{Red}
    \prop_gput:Nnn\g__color_colorants_prop{yellow}{Yellow}
    \def\c__color_model_whitepoint_CIELAB_a_tl{1.0985~1~0.3558}
    \def\c__color_model_whitepoint_CIELAB_b_tl{0.9807~1~1.1822}
    \def\c__color_model_whitepoint_CIELAB_e_tl{1~1~1}
    \expandafter\def\csname c__color_model_whitepoint_CIELAB_d50_tl\endcsname{0.9642~1~0.8251}
    \expandafter\def\csname c__color_model_whitepoint_CIELAB_d55_tl\endcsname{0.9568~1~0.9214}
    \expandafter\def\csname c__color_model_whitepoint_CIELAB_d65_tl\endcsname{0.9504~1~1.0888}
    \expandafter\def\csname c__color_model_whitepoint_CIELAB_d75_tl\endcsname{0.9497~1~1.2261}
    \def\c__color_model_range_CIELAB_tl{0~100~-128~127~-128~127}
    \prop_new:N\g__color_alternative_model_prop
    \prop_gput:Nnn\g__color_alternative_model_prop{cyan}{cmyk}
    \prop_gput:Nnn\g__color_alternative_model_prop{magenta}{cmyk}
    \prop_gput:Nnn\g__color_alternative_model_prop{yellow}{cmyk}
    \prop_gput:Nnn\g__color_alternative_model_prop{black}{cmyk}
    \prop_gput:Nnn\g__color_alternative_model_prop{red}{rgb}
    \prop_gput:Nnn\g__color_alternative_model_prop{green}{rgb}
    \prop_gput:Nnn\g__color_alternative_model_prop{blue}{rgb}
    \prop_new:N\g__color_alternative_values_prop
    \prop_gput:Nnn\g__color_alternative_values_prop{cyan}{1,0,0,0}
    \prop_gput:Nnn\g__color_alternative_values_prop{magenta}{0,1,0,0}
    \prop_gput:Nnn\g__color_alternative_values_prop{yellow}{0,0,1,0}
    \prop_gput:Nnn\g__color_alternative_values_prop{black}{0,0,0,1}
    \prop_gput:Nnn\g__color_alternative_values_prop{red}{1,0,0}
    \prop_gput:Nnn\g__color_alternative_values_prop{green}{0,1,0}
    \prop_gput:Nnn\g__color_alternative_values_prop{blue}{0,0,1}
    % Npe in the real dvips backend must preserve this protected operation.
    \cs_generate_variant:Nn\prop_gput:Nnn{Nee}
    % Saved primitive meanings are independent of later public redefinitions.
    \let\tex_special:D\special
    \let\tex_baselineskip:D\baselineskip
    \let\tex_spacefactor:D\spacefactor \let\tex_vss:D\vss
    \ExplSyntaxOff
    """#
}
