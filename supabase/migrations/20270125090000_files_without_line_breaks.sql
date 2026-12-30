-- What a file is sent as had a line break after every 76 letters (that's
-- how encode writes base64), which the app didn't read: uploaded photos,
-- files and voice messages couldn't be opened. Sent in one piece now.
select private.patch_function('public.report_file_get(text,bigint)', array[
  array[$a$encode(f.data, 'base64')$a$,
        $b$translate(encode(f.data, 'base64'), E'\n', '')$b$]]);
select private.patch_function('public.task_chat_picture(text,bigint)', array[
  array[$a$encode(image, 'base64')$a$,
        $b$translate(encode(image, 'base64'), E'\n', '')$b$]]);
