{ }:
{
  name = "pdf-view";
  dependsOn = [
    "wm"
    "recall-fs"
  ];
  child = {
    name = "pdf_viewer";
    pkg = "pdf_view";
    connect = {
      gui = {
        child = "wm";
      };
      fs = {
        child = "default_fs_rw";
      };
    };
  };
}
