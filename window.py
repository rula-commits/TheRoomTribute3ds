"""Small window around build.py."""
import os, queue, sys, threading, traceback
import tkinter as tk
from tkinter import filedialog, scrolledtext, ttk

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import build


class App(tk.Tk):
    def __init__(self):
        super().__init__()
        self.title("The Room 3DS Builder")
        self.minsize(560, 420)
        self.q = queue.Queue()
        f = ttk.Frame(self, padding=14); f.pack(fill="both", expand=True)
        f.columnconfigure(1, weight=1); f.rowconfigure(4, weight=1)
        self.swf, self.out = tk.StringVar(), tk.StringVar()
        near = [n for n in os.listdir(HERE) if n.lower().endswith(".swf")]
        if near:
            self.swf.set(os.path.join(HERE, near[0]))
        self.out.set(os.path.join(HERE, "The Room", "game"))
        for r, (label, var, cmd) in enumerate((("Original SWF", self.swf, self.pick_swf), ("Output folder", self.out, self.pick_out))):
            ttk.Label(f, text=label).grid(row=r, column=0, sticky="w", pady=4)
            ttk.Entry(f, textvariable=var).grid(row=r, column=1, sticky="ew", padx=8)
            ttk.Button(f, text="Browse...", command=cmd).grid(row=r, column=2)
        self.go = ttk.Button(f, text="Build", command=self.start)
        self.go.grid(row=2, column=0, columnspan=3, sticky="ew", pady=10, ipady=5)
        self.bar = ttk.Progressbar(f, maximum=6); self.bar.grid(row=3, column=0, columnspan=3, sticky="ew")
        self.log = scrolledtext.ScrolledText(f, height=12, state="disabled", wrap="word")
        self.log.grid(row=4, column=0, columnspan=3, sticky="nsew", pady=(10, 0))
        self.after(100, self.poll)

    def pick_swf(self):
        p = filedialog.askopenfilename(filetypes=[("Flash file", "*.swf")])
        if p: self.swf.set(p)

    def pick_out(self):
        p = filedialog.askdirectory()
        if p: self.out.set(os.path.join(p, "The Room", "game"))

    def say(self, text):
        self.q.put(text)

    def start(self):
        if not os.path.isfile(self.swf.get()):
            return self.say("Choose the original SWF first.")
        self.go.config(state="disabled"); self.bar["value"] = 0
        threading.Thread(target=self.work, args=(os.path.abspath(self.swf.get()), os.path.abspath(self.out.get())), daemon=True).start()

    def work(self, swf, out):
        try:
            build.build(swf, out, say=self.say)
            self.say("New console: copy the whole folder above it (The Room) into 3ds on the SD card.")
            self.say("Updating: replace only the game folder on the card.")
        except build.BuildError as e:
            self.say(f"ERROR: {e}")
        except Exception:
            self.say("ERROR:\n" + traceback.format_exc())
        self.q.put(None)

    def poll(self):
        while not self.q.empty():
            t = self.q.get()
            if t is None:
                self.go.config(state="normal"); continue
            if t[1:3] == "/6": self.bar["value"] = int(t[0]) - 0.5
            if t.startswith("Done"): self.bar["value"] = 6
            self.log.config(state="normal"); self.log.insert("end", t + "\n"); self.log.see("end"); self.log.config(state="disabled")
        self.after(100, self.poll)


if __name__ == "__main__":
    App().mainloop()
