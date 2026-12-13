#!/usr/bin/env python3
"""Build T1 Roman, sans and typewriter display faces from the original EC METAFONT 600 dpi pixels.

No source TFM or METAFONT program is edited. Original TFM bytes are embedded
separately; the display font retains exact pixel boundaries and is renamed.
"""
import argparse, base64, hashlib, json, tempfile
from concurrent.futures import ThreadPoolExecutor
from io import BytesIO
from pathlib import Path
from fontTools.ttLib import TTFont
from fontTools import subset
from fontTools.feaLib.builder import addOpenTypeFeaturesFromString
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen
from fontTools.pens.ttGlyphPen import TTGlyphPen
from build_companion_assets import metric_record
from build_cm_glyph_assets import MARKS
from companion_display import font_from_gf, mf_environment, read_gf, run_mf
from cork_encoding import CHARACTERS

ROOT=Path(__file__).resolve().parents[1]
RES=ROOT/'Sources/BarenCore/Resources'
DESIGNS=('0500','0600','0700','0800','0900','1000','1095','1200','1440','1728','2074','2488','2986','3583')
FAMILIES=('ecrm','ecti','ecsl','ecbx','eccc','ecbi')
# t1cmss.fd and t1cmtt.fd use the 8 pt source at all sizes up to 8 pt.
# Keep the earlier 70 IDs stable, including their embedded WOFF2 names.
SMALL_DESIGN_8=('ecss','ecsi','ecsx','ecso','ectt','ecst','ecit','ectc')
NAMES=tuple(p+d for p in FAMILIES for d in DESIGNS) + tuple(
    p+d for p in SMALL_DESIGN_8 for d in DESIGNS[3:])
LIGATURES=('ff','fi','fl','ffi','ffl')
INVENTORY=dict(CHARACTERS)
# Slot 127 has the same logical character as 45, but a separate physical
# outline. Its alternate cmap is selected only for that slot.
INVENTORY[127]='‐'
# U+200B is a default-ignorable character. Browser shapers replace it with the
# space glyph before printing. This internal paint alias selects the original
# empty Cork slot instead; its first cmap value remains U+200B for PDF export.
WORDMARK_PRINT_ALIAS=0xE017

def display(raw, name, metrics):
    _,design,hppp,vppp=read_gf(raw)
    slots,data=font_from_gf(raw,name+'v0',INVENTORY,metrics)
    font=TTFont(BytesIO(data));font.recalcTimestamp=False
    for table in font['cmap'].tables:
        if table.isUnicode(): table.cmap[WORDMARK_PRINT_ALIAS]='s23'
    for mark in MARKS:
        key='combining'+format(mark,'x')
        font['glyf'][key]=TTGlyphPen(None).glyph()
        font['hmtx'][key]=(0,0)
        for table in font['cmap'].tables:
            if table.isUnicode(): table.cmap[mark]=key
    glyphs=font.getGlyphSet()
    scale=1000/font['head'].unitsPerEm
    paths=[None]*256
    for slot in range(11):
        path=SVGPathPen(glyphs)
        glyphs['s'+str(slot)].draw(TransformPen(path,(scale,0,0,scale,0,0)))
        paths[slot]=path.getCommands()
    features=[]
    for i in (3,4,0,1,2):
        text=LIGATURES[i]
        features.append('sub '+' '.join('s'+str(ord(c)) for c in text)+' by s'+str(27+i)+';')
        slots[27+i][text]=0
    addOpenTypeFeaturesFromString(font,'feature liga {\n'+'\n'.join(features)+'\n} liga;')
    out=BytesIO();font.save(out)
    original=base64.b64encode(out.getvalue()).decode()
    for table in font['cmap'].tables:
        if table.isUnicode(): table.cmap[45]='s127'
    for record in font['name'].names:
        if record.nameID in (1,3,4,6):
            record.string=record.toUnicode().replace(name+'v0',name+'v1').encode(record.getEncoding())
    out=BytesIO();font.save(out)
    slots[127]['-']=1
    alternate=base64.b64encode(out.getvalue()).decode()
    # A logical accented i/j must select the physical dotless glyph without
    # substituting the copied Unicode text. Keep these cmap choices isolated
    # from ordinary dotted i/j and from bare \i/\j in the original variant.
    for table in font['cmap'].tables:
        if table.isUnicode():
            table.cmap={code:glyph for code,glyph in table.cmap.items() if code in (32,*MARKS)}
            table.cmap.update({ord('i'):'s25',ord('j'):'s26'})
    for record in font['name'].names:
        if record.nameID in (1,3,4,6):
            record.string=record.toUnicode().replace(name+'v1',name+'v2').encode(record.getEncoding())
    options=subset.Options();options.name_IDs=['*'];options.name_legacy=True;options.name_languages=['*']
    keep=subset.Subsetter(options=options);keep.populate(unicodes=(32,ord('i'),ord('j'),*MARKS));keep.subset(font)
    out=BytesIO();font.save(out)
    slots[25]['i']=2;slots[26]['j']=2
    return {'id':name,'format':'woff2','fonts':[original,alternate,base64.b64encode(out.getvalue()).decode()],
            'slots':slots,'paths':paths,
            'printAliases':{'23':{'logical':'\u200b','paint':chr(WORDMARK_PRINT_ALIAS)}},
            'bitmapPixelSizeEM':[1/(design*hppp),1/(design*vppp)]}

def build(texmf,root,workers):
    env=mf_environment(texmf.resolve())
    run_mf(['-ini','plain; input modes; dump'],root,env)
    names=NAMES
    def one(item):
        i,name=item;work=root/name;work.mkdir()
        (work/'plain.base').symlink_to(root/'plain.base')
        original=(texmf/'fonts/tfm/jknappen/ec'/(name+'.tfm')).read_bytes()
        if original!=(RES/(name+'.tfm')).read_bytes():raise ValueError('Changed original TFM: '+name)
        run_mf(['&plain','\\mode:=ljfour; mode_setup; input '+name],work,env)
        return name,display((work/(name+'.600gf')).read_bytes(),'BarenEC'+str(i),metric_record(original))
    with ThreadPoolExecutor(max_workers=workers) as pool:faces=dict(pool.map(one,enumerate(names)))
    sources=set()
    for record in root.rglob('*.fls'):
        for line in record.read_text().splitlines():
            if line.startswith('INPUT ') and line.endswith('.mf'):
                path=Path(line[6:]).resolve()
                if path.is_relative_to(texmf.resolve()):sources.add(path)
    pins=''.join(hashlib.sha256(p.read_bytes()).hexdigest()+' '+str(p.relative_to(texmf.resolve()))+'\n' for p in sorted(sources))
    tfm=''.join(hashlib.sha256((RES/(n+'.tfm')).read_bytes()).hexdigest()+' '+n+'.tfm\n' for n in sorted(names))
    return (json.dumps(faces,separators=(',',':'))+'\n').encode(),pins,tfm

if __name__=='__main__':
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--texmf',type=Path,required=True);ap.add_argument('--jobs',type=int,default=2)
    ap.add_argument('--output',type=Path,default=RES/'BarenECDisplay.json');ap.add_argument('--check',action='store_true')
    a=ap.parse_args()
    with tempfile.TemporaryDirectory() as temp:data,pins,tfm=build(a.texmf,Path(temp),a.jobs)
    outputs={a.output:data,ROOT/'Notices/EC-text-display-sources.sha256':pins.encode(),ROOT/'Notices/EC-text-TFM.sha256':tfm.encode()}
    for path,data in outputs.items():
        if a.check:
            if path.read_bytes()!=data:raise SystemExit('Rebuilt input or data differs: '+str(path))
        else:path.write_bytes(data)
    print(f'{len(NAMES)} original EC metrics and 600 dpi display faces '+('matched' if a.check else 'built'))
