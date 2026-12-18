import type { Metadata, Viewport } from "next";
import localFont from "next/font/local";
import ThemeToggle from "../components/ThemeToggle";
import "./globals.css";
import { DialogProvider } from "@/components/Dialogs";
import { UndoProvider } from "@/components/Undo";
import AuthGate from "@/components/AuthGate";

const dyslexic = localFont({
  src: [
    { path: "./fonts/OpenDyslexic-Regular.otf", weight: "400", style: "normal" },
    { path: "./fonts/OpenDyslexic-Italic.otf", weight: "400", style: "italic" },
    { path: "./fonts/OpenDyslexic-Bold.otf", weight: "700", style: "normal" },
    { path: "./fonts/OpenDyslexic-BoldItalic.otf", weight: "700", style: "italic" },
  ],
  variable: "--font-dyslexic",
});

export const metadata: Metadata = {
  title: "Movie Tracker",
  appleWebApp: { capable: true, title: "Movies", statusBarStyle: "default" },
};

export const viewport: Viewport = {
  // colour of the browser/status bar, matching each theme
  themeColor: [
    { media: "(prefers-color-scheme: light)", color: "#f3ece1" },
    { media: "(prefers-color-scheme: dark)", color: "#000000" },
  ],
  viewportFit: "cover", // lets env(safe-area-inset-*) work on iPhone
};

// runs before the page is painted, so dark mode doesn't flash white first
const themeScript = `
try {
  document.documentElement.dataset.theme = localStorage.getItem("theme") ??
    (matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "light");
} catch {}
`;

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en" suppressHydrationWarning className={dyslexic.variable}>
      <head>
        <script dangerouslySetInnerHTML={{ __html: themeScript }} />
      </head>
      <body className="min-h-screen bg-bg font-sans text-fg antialiased">
        <DialogProvider>
          <UndoProvider>
            <AuthGate>{children}</AuthGate>
          </UndoProvider>
          <ThemeToggle />
        </DialogProvider>
      </body>
    </html>
  );
}