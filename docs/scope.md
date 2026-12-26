# Not in this version

- **The Interactions API** (`/v1beta/interactions`), Google's newer
  stateful interface, the Live API (WebSockets), the Batch API and file
  search stores. `call` reaches the plain HTTP ones.
- **Vertex AI™.** The same models through Google Cloud need another
  configuration: an OAuth bearer token instead of the key (a service
  account's, through `oauthext.googleServiceAccount` with the
  `cloud-platform` scope, refreshed before it expires), regional endpoints
  (`https://<region>-aiplatform.googleapis.com/v1/projects/<project>/locations/<region>/publishers/google/models/<model>:generateContent`),
  `cachedContents` under the project and location, and media from Cloud
  Storage (`gs://` URIs in `fileData`) instead of the Files API. Requests,
  replies and errors keep their shape, so it is a client variant (an auth
  mode and a path builder), planned for later.
- **Multimodal embeddings** of `gemini-embedding-2` (images, audio, video):
  `embed` sends text; send other parts with `call`.
