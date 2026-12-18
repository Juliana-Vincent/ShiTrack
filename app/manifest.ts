import type { MetadataRoute } from "next";

export default function manifest(): MetadataRoute.Manifest {
  return {
    name: "Movie Tracker",
    short_name: "Movies",
    start_url: "/",
    display: "standalone",          // opens like an app, no Safari bar
    background_color: "#f3ece1",
    theme_color: "#f3ece1",
    icons: [
      { src: "/icon-192.png", sizes: "192x192", type: "image/png" },
      { src: "/icon-512.png", sizes: "512x512", type: "image/png" },
    ],
  };
}