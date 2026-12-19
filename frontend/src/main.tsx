// Application entry point: mounts the React SPA into #root.
// The production bundle is served by unprivileged Nginx, which also proxies
// /api, /health and /ready to the backend service.
import React from "react";
import ReactDOM from "react-dom/client";
import App from "./App";
import "./styles.css";

ReactDOM.createRoot(document.getElementById("root")!).render(
  <React.StrictMode>
    <App />
  </React.StrictMode>,
);
