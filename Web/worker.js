"use strict";
self.onmessage = async ({data}) => {
  const start = performance.now();
  try {
    const module = data.module || await WebAssembly.compile(data.bytes);
    const {document,auxiliary} = await BarenWASI.compileProject(module,data.project);
    if (document.producer !== "baren-swift") throw new Error("The compiler did not return Baren Swift output.");
    self.postMessage({ok:true,document,auxiliary,elapsed:performance.now()-start});
  } catch (error) {
    self.postMessage({ok:false,error:String(error.message || error)});
  }
};
