document.getElementById("uploadForm").onsubmit = function (e) {
    const files = document.querySelector("input[type=file]").files;
    const container = document.getElementById("progressContainer");
    container.innerHTML = "";

    Array.from(files).forEach((file) => {
        const div = document.createElement("div");
        div.innerHTML = `<div>${file.name}</div><div class="progress-bar"><div class="progress-fill" id="p_${file.name}"></div></div>`;
        container.appendChild(div);

        const xhr = new XMLHttpRequest();
        xhr.open("POST", "/upload", true);
        xhr.upload.onprogress = (e) => {
            if (e.lengthComputable) {
                const percent = (e.loaded / e.total) * 100;
                document.getElementById(`p_${file.name}`).style.width =
                    percent + "%";
            }
        };
        const form = new FormData();
        form.append("files", file);
        xhr.send(form);
    });
    e.preventDefault();
};
