import { useState } from "react";
import { forgetPictureLinks, Modal, SignedImage, useSignedUrl } from "../../components/ui.tsx";
import { ImageViewer } from "../../components/ImageViewer.tsx";
import { initials } from "../../lib/format.ts";

/** The agency logo in the header. Clicking it opens a centred preview of the stored logo (the same signed link the header already holds, so nothing is fetched again).
 *  With no logo, or one that cannot be shown, it opens a plain card with the agency name instead of a broken picture. The same component serves every role. */
export function AgencyLogoButton({ fileId, name }: { fileId?: string | null; name: string }) {
  const q = useSignedUrl(fileId), [open, setOpen] = useState(false);
  const renew = async () => { forgetPictureLinks([fileId!]); return (await q.refetch()).data?.url; };
  return (
    <>
      <button type="button" className="x-agency-logo x-agency-logo-btn" data-testid="agency-logo-btn" aria-haspopup="dialog" aria-label={fileId ? `View ${name} logo` : `${name}: no logo uploaded`} onClick={() => setOpen(true)}>
        <SignedImage fileId={fileId} alt="" fallback={<>{initials(name)}</>} />
      </button>
      {open && fileId && <ImageViewer url={q.data?.url ?? null} loading={q.isFetching && !q.isError} alt={`${name} logo`} onClose={() => setOpen(false)} onRetry={renew} />}
      {open && !fileId && (
        <Modal title={name} onClose={() => setOpen(false)}>
          <div className="x-logo-empty" data-testid="agency-logo-empty"><span className="x-logo-empty-mark" aria-hidden="true">{initials(name)}</span><b>{name}</b><span className="muted">No logo has been uploaded for this agency yet.</span></div>
        </Modal>)}
    </>
  );
}
